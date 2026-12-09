module i2c_filt (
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

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WR, S_TX} state_t;

    state_t state;

    logic scl_f, sda_f, scl_p, sda_p;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       got_ptr;
    logic       rw_r;
    logic       mack;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic [7:0] nb;
    assign nb = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            cnt     <= 4'd0;
            shift   <= 8'd0;
            tx      <= 8'd0;
            ptr     <= 8'd0;
            got_ptr <= 1'b0;
            rw_r    <= 1'b0;
            mack    <= 1'b0;
            sda_o   <= 1'b1;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= S_ADDR;
                cnt     <= 4'd0;
                got_ptr <= 1'b0;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_WR: begin
                        if (cnt < 4'd8) begin
                            shift <= nb;
                            cnt   <= cnt + 4'd1;
                            if (cnt == 4'd7) begin
                                if (state == S_ADDR) begin
                                    rw_r <= nb[0];
                                    if (nb[7:1] != 7'h3C) begin
                                        state <= S_IDLE;
                                    end
                                end else begin
                                    if (!got_ptr) begin
                                        ptr     <= nb;
                                        got_ptr <= 1'b1;
                                    end else begin
                                        ptr <= ptr + 8'd1;
                                        case (ptr)
                                            8'd0: reg0_o <= nb;
                                            8'd1: reg1_o <= nb;
                                            8'd2: reg2_o <= nb;
                                            8'd3: reg3_o <= nb;
                                            default: ;
                                        endcase
                                    end
                                end
                            end
                        end else begin
                            cnt <= 4'd9;
                        end
                    end
                    S_TX: begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else begin
                            mack <= ~sda_f;
                            cnt  <= 4'd9;
                        end
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR, S_WR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            if (state == S_ADDR) begin
                                if (rw_r) begin
                                    state <= S_TX;
                                    sda_o <= rd_data[7];
                                    tx    <= {rd_data[6:0], 1'b0};
                                end else begin
                                    state   <= S_WR;
                                    got_ptr <= 1'b0;
                                end
                            end
                        end
                    end
                    S_TX: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (mack) begin
                                sda_o <= rd_data[7];
                                tx    <= {rd_data[6:0], 1'b0};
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
