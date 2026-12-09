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
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd5) begin
                q   <= s2;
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

    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_PTR,
        S_WDATA,
        S_ACK_PRE,
        S_ACK_HOLD,
        S_TX,
        S_MACK,
        S_MLOAD
    } state_t;

    state_t state, nxt_rx;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] tx_shift;
    logic [3:0] bitcnt;
    logic       is_read;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0: rdval = reg0_o;
            8'd1: rdval = reg1_o;
            8'd2: rdval = reg2_o;
            8'd3: rdval = reg3_o;
            8'd4: rdval = reg4_i;
            8'd5: rdval = reg5_i;
            8'd6: rdval = reg6_i;
            8'd7: rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    logic [7:0] rxbyte;
    assign rxbyte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
            sda_o    <= 1'b1;
            state    <= S_IDLE;
            nxt_rx   <= S_PTR;
            bitcnt   <= 4'd0;
            shreg    <= 8'd0;
            tx_shift <= 8'd0;
            is_read  <= 1'b0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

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

                    S_ADDR, S_PTR, S_WDATA: begin
                        if (scl_rise) begin
                            shreg  <= rxbyte;
                            bitcnt <= bitcnt + 4'd1;
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                case (state)
                                    S_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            is_read <= rxbyte[0];
                                            nxt_rx  <= S_PTR;
                                            state   <= S_ACK_PRE;
                                        end else begin
                                            state <= S_IDLE;
                                            sda_o <= 1'b1;
                                        end
                                    end
                                    S_PTR: begin
                                        ptr    <= rxbyte;
                                        nxt_rx <= S_WDATA;
                                        state  <= S_ACK_PRE;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            8'd3: reg3_o <= rxbyte;
                                            default: ;
                                        endcase
                                        ptr    <= ptr + 8'd1;
                                        nxt_rx <= S_WDATA;
                                        state  <= S_ACK_PRE;
                                    end
                                endcase
                            end
                        end
                    end

                    S_ACK_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK_HOLD;
                        end
                    end

                    S_ACK_HOLD: begin
                        if (scl_fall) begin
                            bitcnt <= 4'd0;
                            if (is_read) begin
                                sda_o    <= rdval[7];
                                tx_shift <= {rdval[6:0], 1'b0};
                                ptr      <= ptr + 8'd1;
                                state    <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt_rx;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_MACK;
                            end else begin
                                sda_o    <= tx_shift[7];
                                tx_shift <= {tx_shift[6:0], 1'b0};
                            end
                        end
                    end

                    S_MACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_MLOAD;
                        end
                    end

                    S_MLOAD: begin
                        if (scl_fall) begin
                            sda_o    <= rdval[7];
                            tx_shift <= {rdval[6:0], 1'b0};
                            ptr      <= ptr + 8'd1;
                            bitcnt   <= 4'd0;
                            state    <= S_TX;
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
