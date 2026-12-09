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

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WR, S_TX} state_t;
    state_t state;

    // synchronizers and glitch filter
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [3:0] bitcnt;
    logic       have_ptr;
    logic       first;
    logic       mack;

    logic rise, fall, start_c, stop_c;
    logic [7:0] rd;

    always_comb begin
        rise    = scl_f & ~scl_p;
        fall    = ~scl_f & scl_p;
        start_c = scl_f & sda_p & ~sda_f;
        stop_c  = scl_f & ~sda_p & sda_f;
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
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f <= 1'b1; sda_f <= 1'b1; scl_p <= 1'b1; sda_p <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
            state <= S_IDLE;
            sda_o <= 1'b1;
            reg0_o <= 8'h00; reg1_o <= 8'h00; reg2_o <= 8'h00; reg3_o <= 8'h00;
            ptr <= 8'h00; sh <= 8'h00; tx_sh <= 8'h00;
            bitcnt <= 4'd0; have_ptr <= 1'b0; first <= 1'b0; mack <= 1'b0;
        end else begin
            // synchronizers
            scl_s1 <= scl; scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            // glitch filter: accept change after 5 consecutive differing samples
            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin scl_f <= scl_s2; scl_cnt <= 3'd0; end
                else scl_cnt <= scl_cnt + 3'd1;
            end else scl_cnt <= 3'd0;
            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin sda_f <= sda_s2; sda_cnt <= 3'd0; end
                else sda_cnt <= sda_cnt + 3'd1;
            end else sda_cnt <= 3'd0;
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state  <= S_IDLE;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (rise) begin
                case (state)
                    S_ADDR, S_WR: begin
                        if (bitcnt < 4'd8) begin
                            sh <= {sh[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else if (bitcnt == 4'd8) begin
                            bitcnt <= 4'd9;
                        end
                    end
                    S_TX: begin
                        if (bitcnt < 4'd8) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else if (bitcnt == 4'd8) begin
                            mack   <= ~sda_f;
                            bitcnt <= 4'd9;
                        end
                    end
                    default: ;
                endcase
            end else if (fall) begin
                case (state)
                    S_ADDR: begin
                        if (bitcnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                if (sh[0]) begin
                                    state <= S_TX;
                                    tx_sh <= rd;
                                    ptr   <= ptr + 8'd1;
                                    first <= 1'b1;
                                end else begin
                                    state    <= S_WR;
                                    have_ptr <= 1'b0;
                                end
                            end else begin
                                state <= S_IDLE;
                            end
                        end
                    end
                    S_WR: begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (!have_ptr) begin
                                ptr      <= sh;
                                have_ptr <= 1'b1;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else if (bitcnt == 4'd9) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                        end
                    end
                    S_TX: begin
                        if (bitcnt >= 4'd1 && bitcnt <= 4'd7) begin
                            sda_o <= tx_sh[6];
                            tx_sh <= {tx_sh[6:0], 1'b0};
                        end else if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (bitcnt == 4'd9) begin
                            bitcnt <= 4'd0;
                            if (first) begin
                                first <= 1'b0;
                                sda_o <= tx_sh[7];
                            end else if (mack) begin
                                tx_sh <= rd;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd[7];
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
