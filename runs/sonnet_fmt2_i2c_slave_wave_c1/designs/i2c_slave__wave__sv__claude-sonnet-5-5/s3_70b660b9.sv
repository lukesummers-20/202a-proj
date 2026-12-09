module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s0, s1;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s0  <= 1'b1;
            s1  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s0 <= d;
            s1 <= s0;
            if (s1 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s1;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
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

    typedef enum logic [2:0] {IDLE, ADDR, PTR, WDATA, RDATA} state_t;

    state_t     state;
    logic       scl_f, sda_f, scl_d, sda_d;
    logic [3:0] bitcnt;
    logic [7:0] shift, txd, ptr, txbyte;
    logic       rw, ack_m;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & sda_d & ~sda_f;
    assign stop_c   = scl_f & ~sda_d & sda_f;

    always_comb begin
        case (ptr)
            8'd0:    txbyte = reg0_o;
            8'd1:    txbyte = reg1_o;
            8'd2:    txbyte = reg2_o;
            8'd3:    txbyte = reg3_o;
            8'd4:    txbyte = reg4_i;
            8'd5:    txbyte = reg5_i;
            8'd6:    txbyte = reg6_i;
            8'd7:    txbyte = reg7_i;
            default: txbyte = 8'h00;
        endcase
    end

    logic match;
    assign match = (shift[7:1] == 7'h3C);

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            shift  <= 8'd0;
            txd    <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            ack_m  <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            if (start_c) begin
                state  <= ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state  <= IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    ADDR, PTR, WDATA: begin
                        if (bitcnt < 4'd8) begin
                            shift  <= {shift[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                    RDATA: begin
                        if (bitcnt < 4'd8) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else if (bitcnt == 4'd9) begin
                            ptr   <= ptr + 8'd1;
                            ack_m <= ~sda_f;
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    ADDR: begin
                        if (bitcnt == 4'd8) begin
                            if (match) begin
                                sda_o  <= 1'b0;
                                bitcnt <= 4'd9;
                                rw     <= shift[0];
                            end else begin
                                state  <= IDLE;
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                            end
                        end else if (bitcnt == 4'd9) begin
                            bitcnt <= 4'd0;
                            if (rw) begin
                                state <= RDATA;
                                txd   <= txbyte;
                                sda_o <= txbyte[7];
                            end else begin
                                state <= PTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    PTR: begin
                        if (bitcnt == 4'd8) begin
                            ptr    <= shift;
                            sda_o  <= 1'b0;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= WDATA;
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
                            ptr    <= ptr + 8'd1;
                            sda_o  <= 1'b0;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    RDATA: begin
                        if (bitcnt != 4'd0 && bitcnt < 4'd8) begin
                            sda_o <= txd[~bitcnt[2:0]];
                        end else if (bitcnt == 4'd8) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd9;
                        end else if (bitcnt == 4'd9) begin
                            if (ack_m) begin
                                bitcnt <= 4'd0;
                                txd    <= txbyte;
                                sda_o  <= txbyte[7];
                            end else begin
                                state  <= IDLE;
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
