module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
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

    typedef enum logic [2:0] {
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_RX   = 3'd2,
        S_ACK  = 3'd3,
        S_TX   = 3'd4,
        S_MACK = 3'd5
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = ~sda_f & sda_p & scl_f;
    assign stop_c   = sda_f & ~sda_p & scl_f;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic       rw;
    logic       first;
    logic       mack;

    logic [7:0] rd_val;
    always_comb begin
        rd_val = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rd_val = reg0_o;
                3'd1: rd_val = reg1_o;
                3'd2: rd_val = reg2_o;
                3'd3: rd_val = reg3_o;
                3'd4: rd_val = reg4_i;
                3'd5: rd_val = reg5_i;
                3'd6: rd_val = reg6_i;
                default: rd_val = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            sh     <= 8'h00;
            tx     <= 8'h00;
            cnt    <= 4'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            mack   <= 1'b1;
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

                    S_ADDR, S_RX: begin
                        if (scl_rise && cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            if (state == S_ADDR) begin
                                if (sh[7:1] == 7'h3C) begin
                                    rw    <= sh[0];
                                    first <= 1'b1;
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                if (first) begin
                                    ptr   <= sh;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: reg0_o <= sh;
                                        8'd1: reg1_o <= sh;
                                        8'd2: reg2_o <= sh;
                                        8'd3: reg3_o <= sh;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt >= 4'd8) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                state <= S_MACK;
                                mack  <= 1'b1;
                            end else begin
                                sda_o <= tx[3'd7 - cnt[2:0]];
                            end
                        end
                    end

                    S_MACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            mack <= sda_f;
                        end else if (scl_fall) begin
                            if (!mack) begin
                                cnt   <= 4'd0;
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_TX;
                            end else begin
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
