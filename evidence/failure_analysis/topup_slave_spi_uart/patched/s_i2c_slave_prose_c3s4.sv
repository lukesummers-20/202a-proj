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
            end else if (cnt == 3'd4) begin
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
        S_ADDR_ACK,
        S_PTR,
        S_PTR_ACK,
        S_WR,
        S_WR_ACK,
        S_RD,
        S_RD_ACK
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [3:0] cnt;
    logic       dir_rd;
    logic       m_nack;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            m_nack <= 1'b0;
            dir_rd <= 1'b0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        if (scl_rise && cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                dir_rd <= sh[0];
                                sda_o  <= 1'b0;
                                state  <= S_ADDR_ACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ADDR_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (dir_rd) begin
                                sh    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_RD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_PTR;
                            end
                        end
                    end

                    S_PTR: begin
                        if (scl_rise && cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            state <= S_PTR_ACK;
                        end
                    end

                    S_PTR_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WR;
                        end
                    end

                    S_WR: begin
                        if (scl_rise && cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                            state <= S_WR_ACK;
                        end
                    end

                    S_WR_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WR;
                        end
                    end

                    S_RD: begin
                        if (scl_fall) begin
                            if (cnt < 4'd7) begin
                                sda_o <= sh[6];
                                sh    <= {sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end else begin
                                sda_o  <= 1'b1;
                                ptr    <= ptr + 8'd1;
                                m_nack <= 1'b1;
                                state  <= S_RD_ACK;
                            end
                        end
                    end

                    S_RD_ACK: begin
                        if (scl_rise) begin
                            m_nack <= sda_f;
                        end else if (scl_fall) begin
                            if (!m_nack) begin
                                cnt   <= 4'd0;
                                sh    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_RD;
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
