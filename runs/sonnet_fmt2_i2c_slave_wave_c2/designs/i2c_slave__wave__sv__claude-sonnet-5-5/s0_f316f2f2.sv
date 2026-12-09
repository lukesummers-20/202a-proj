module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
            end
        end
    end
endmodule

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

    typedef enum logic [2:0] {IDLE, ADDR, WPTR, WDATA, RDATA} st_t;

    st_t        state;
    logic       scl_f, sda_f, scl_p, sda_p;
    logic [3:0] bitcnt;
    logic [7:0] shift, tx, ptr;
    logic       rw, ack_m;
    logic [7:0] rd;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic start, stop, scl_rise, scl_fall;
    always_comb begin
        start    = sda_p & ~sda_f & scl_f & scl_p;
        stop     = ~sda_p & sda_f & scl_f & scl_p;
        scl_rise = ~scl_p & scl_f;
        scl_fall = scl_p & ~scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            bitcnt <= 4'd0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            ack_m  <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (start) begin
                state  <= ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop) begin
                state  <= IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (scl_rise) begin
                if (bitcnt != 4'd9) bitcnt <= bitcnt + 4'd1;
                if ((state == ADDR || state == WPTR || state == WDATA) && bitcnt < 4'd8)
                    shift <= {shift[6:0], sda_f};
                if (state == RDATA && bitcnt == 4'd8)
                    ack_m <= ~sda_f;
            end else if (scl_fall) begin
                case (state)
                    ADDR: begin
                        if (bitcnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= shift[0];
                            end else begin
                                state <= IDLE;
                                sda_o <= 1'b1;
                            end
                        end else if (bitcnt == 4'd9) begin
                            bitcnt <= 4'd0;
                            if (rw) begin
                                state <= RDATA;
                                tx    <= rd;
                                sda_o <= rd[7];
                            end else begin
                                state <= WPTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    WPTR: begin
                        if (bitcnt == 4'd8) begin
                            ptr   <= shift;
                            sda_o <= 1'b0;
                        end else if (bitcnt == 4'd9) begin
                            state  <= WDATA;
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    WDATA: begin
                        if (bitcnt == 4'd8) begin
                            case (ptr)
                                8'd0:    reg0_o <= shift;
                                8'd1:    reg1_o <= shift;
                                8'd2:    reg2_o <= shift;
                                8'd3:    reg3_o <= shift;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    RDATA: begin
                        if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                            tx    <= {tx[6:0], 1'b0};
                            sda_o <= tx[6];
                        end else if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end else if (bitcnt == 4'd9) begin
                            bitcnt <= 4'd0;
                            if (ack_m) begin
                                tx    <= rd;
                                sda_o <= rd[7];
                            end else begin
                                state <= IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
