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

    typedef enum logic [2:0] {
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_WPTR = 3'd2,
        S_WDAT = 3'd3,
        S_RDAT = 3'd4
    } state_t;

    state_t state;

    // synchronizers
    logic [1:0] scl_s, sda_s;
    // filtered signals
    logic       scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 2'b11;
            sda_s <= 2'b11;
            scl_f <= 1'b1;
            sda_f <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
            scl_c <= 3'd0;
            sda_c <= 3'd0;
        end else begin
            scl_s <= {scl_s[0], scl};
            sda_s <= {sda_s[0], sda_i};
            scl_p <= scl_f;
            sda_p <= sda_f;
            // glitch filter: change only after 5 consecutive differing samples
            if (scl_s[1] != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s[1];
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s[1] != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s[1];
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    logic start_c, stop_c, scl_rise, scl_fall;
    always_comb begin
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
    end

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] txsh;
    logic [3:0] bitcnt;
    logic       rd;
    logic       mack;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            rd     <= 1'b0;
            mack   <= 1'b0;
            shift  <= 8'd0;
            txsh   <= 8'd0;
        end else begin
            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state  <= S_IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (scl_rise && state != S_IDLE) begin
                if (bitcnt < 4'd8) begin
                    bitcnt <= bitcnt + 4'd1;
                    if (state != S_RDAT)
                        shift <= {shift[6:0], sda_f};
                end else if (bitcnt == 4'd8) begin
                    bitcnt <= 4'd9;
                    case (state)
                        S_WPTR: ptr <= shift;
                        S_WDAT: begin
                            case (ptr)
                                8'd0: reg0_o <= shift;
                                8'd1: reg1_o <= shift;
                                8'd2: reg2_o <= shift;
                                8'd3: reg3_o <= shift;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                        S_RDAT: begin
                            ptr  <= ptr + 8'd1;
                            mack <= ~sda_f;
                        end
                        default: ;
                    endcase
                end
            end else if (scl_fall && state != S_IDLE) begin
                if (bitcnt == 4'd8) begin
                    case (state)
                        S_ADDR: begin
                            if (shift[7:1] == 7'h3C) begin
                                rd    <= shift[0];
                                sda_o <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        S_WPTR, S_WDAT: sda_o <= 1'b0;
                        S_RDAT:         sda_o <= 1'b1;
                        default: ;
                    endcase
                end else if (bitcnt == 4'd9) begin
                    bitcnt <= 4'd0;
                    case (state)
                        S_ADDR: begin
                            if (rd) begin
                                state <= S_RDAT;
                                sda_o <= rdata[7];
                                txsh  <= {rdata[6:0], 1'b0};
                            end else begin
                                state <= S_WPTR;
                                sda_o <= 1'b1;
                            end
                        end
                        S_WPTR: begin
                            state <= S_WDAT;
                            sda_o <= 1'b1;
                        end
                        S_WDAT: sda_o <= 1'b1;
                        S_RDAT: begin
                            if (mack) begin
                                sda_o <= rdata[7];
                                txsh  <= {rdata[6:0], 1'b0};
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        default: ;
                    endcase
                end else if (bitcnt != 4'd0) begin
                    if (state == S_RDAT) begin
                        sda_o <= txsh[7];
                        txsh  <= {txsh[6:0], 1'b0};
                    end
                end
            end
        end
    end

endmodule
