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

    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_RX,
        S_ACK,
        S_TX,
        S_MACK
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_prev, sda_prev;
    logic scl_rise, scl_fall, start_c, stop_c;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    assign scl_rise = scl_f & ~scl_prev;
    assign scl_fall = ~scl_f & scl_prev;
    assign start_c  = sda_prev & ~sda_f & scl_f;
    assign stop_c   = ~sda_prev & sda_f & scl_f;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] txs;
    logic [3:0] bitcnt;
    logic       isread;
    logic       first;
    logic       mack;

    logic [7:0] rd;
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
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            ptr      <= 8'h00;
            shift    <= 8'h00;
            txs      <= 8'h00;
            bitcnt   <= 4'd0;
            isread   <= 1'b0;
            first    <= 1'b0;
            mack     <= 1'b0;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;

            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_RX: begin
                        if (scl_rise && bitcnt < 4'd8) begin
                            shift  <= {shift[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else if (scl_fall && bitcnt == 4'd8) begin
                            if (state == S_ADDR) begin
                                if (shift[7:1] == 7'h3C) begin
                                    isread <= shift[0];
                                    first  <= 1'b1;
                                    sda_o  <= 1'b0;
                                    state  <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                if (first) begin
                                    ptr   <= shift;
                                    first <= 1'b0;
                                end else begin
                                    case (ptr)
                                        8'd0: reg0_o <= shift;
                                        8'd1: reg1_o <= shift;
                                        8'd2: reg2_o <= shift;
                                        8'd3: reg3_o <= shift;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                sda_o <= 1'b0;
                                state <= S_ACK;
                            end
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (isread) begin
                                sda_o  <= rd[7];
                                txs    <= {rd[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                state  <= S_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                mack  <= 1'b0;
                                state <= S_MACK;
                            end else begin
                                sda_o  <= txs[7];
                                txs    <= {txs[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end else if (scl_fall) begin
                            if (mack) begin
                                sda_o  <= rd[7];
                                txs    <= {rd[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                state  <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
