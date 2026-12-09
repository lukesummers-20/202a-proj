module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    localparam logic [6:0] DEV_ADDR = 7'h3C;
    localparam logic [3:0] FILT_N   = 4'd7;

    typedef enum logic [2:0] {S_IDLE, S_ADDR, S_WPTR, S_WDATA, S_READ} state_t;

    typedef struct packed {
        logic       s1;
        logic       s2;
        logic       f;
        logic       q;
        logic [3:0] cnt;
    } filt_t;

    filt_t fscl, fsda;

    // synchronizer + glitch filter
    always_ff @(posedge clk) begin
        if (rst) begin
            fscl <= '{s1:1'b1, s2:1'b1, f:1'b1, q:1'b1, cnt:4'd0};
            fsda <= '{s1:1'b1, s2:1'b1, f:1'b1, q:1'b1, cnt:4'd0};
        end else begin
            fscl.s1 <= scl;   fscl.s2 <= fscl.s1; fscl.q <= fscl.f;
            fsda.s1 <= sda_i; fsda.s2 <= fsda.s1; fsda.q <= fsda.f;
            if (fscl.s2 != fscl.f) begin
                if (fscl.cnt == FILT_N) begin
                    fscl.f   <= fscl.s2;
                    fscl.cnt <= 4'd0;
                end else fscl.cnt <= fscl.cnt + 4'd1;
            end else fscl.cnt <= 4'd0;
            if (fsda.s2 != fsda.f) begin
                if (fsda.cnt == FILT_N) begin
                    fsda.f   <= fsda.s2;
                    fsda.cnt <= 4'd0;
                end else fsda.cnt <= fsda.cnt + 4'd1;
            end else fsda.cnt <= 4'd0;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = fscl.f & ~fscl.q;
        scl_fall = ~fscl.f & fscl.q;
        start_c  = fscl.f & fscl.q & fsda.q & ~fsda.f;
        stop_c   = fscl.f & fscl.q & ~fsda.q & fsda.f;
    end

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;   // 1 = master acknowledged
    logic [7:0] rd_val;

    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            bitcnt <= 4'd0;
            shreg  <= 8'd0;
            tx     <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_c) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= S_IDLE;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (state != S_IDLE) begin
            if (scl_rise) begin
                if (bitcnt < 4'd8) shreg <= {shreg[6:0], fsda.f};
                else               mack  <= ~fsda.f;
            end else if (scl_fall && seen_rise) begin
                if (bitcnt < 4'd8) begin
                    bitcnt <= bitcnt + 4'd1;
                    if (bitcnt == 4'd7) begin
                        // entering acknowledge phase
                        case (state)
                            S_ADDR: begin
                                if (shreg[7:1] == DEV_ADDR) begin
                                    sda_o <= 1'b0;
                                    rw    <= shreg[0];
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                            S_WPTR: begin
                                sda_o <= 1'b0;
                                ptr   <= shreg;
                            end
                            S_WDATA: begin
                                sda_o <= 1'b0;
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                            S_READ: sda_o <= 1'b1;
                            default: sda_o <= 1'b1;
                        endcase
                    end else if (state == S_READ) begin
                        sda_o <= tx[7];
                        tx    <= {tx[6:0], 1'b0};
                    end
                end else begin
                    // end of acknowledge phase
                    bitcnt <= 4'd0;
                    case (state)
                        S_ADDR: begin
                            if (rw) begin
                                state <= S_READ;
                                sda_o <= rd_val[7];
                                tx    <= {rd_val[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_WPTR;
                                sda_o <= 1'b1;
                            end
                        end
                        S_WPTR, S_WDATA: begin
                            state <= S_WDATA;
                            sda_o <= 1'b1;
                        end
                        S_READ: begin
                            if (mack) begin
                                sda_o <= rd_val[7];
                                tx    <= {rd_val[6:0], 1'b0};
                                ptr   <= ptr + 8'd1;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        default: sda_o <= 1'b1;
                    endcase
                end
            end
        end else begin
            sda_o <= 1'b1;
        end
    end

logic seen_rise;
always_ff @(posedge clk) if (rst||start_c) seen_rise<=1'b0; else if (scl_rise) seen_rise<=1'b1;
endmodule
