module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [3:0] h;
    logic [4:0] win;

    always_comb win = {h, s2};

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
            h  <= 4'hF;
            q  <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            h  <= win[3:0];
            if (win == 5'b11111)      q <= 1'b1;
            else if (win == 5'b00000) q <= 1'b0;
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
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_PTR   = 3'd2,
        S_WDATA = 3'd3,
        S_RDATA = 3'd4
    } state_t;

    state_t state;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [3:0] cnt;
    logic [7:0] shift, ptr, tx;
    logic dir, nack;
    logic [7:0] rd;
    logic scl_rise, scl_fall, start_c, stop_c;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    always_comb begin
        rd = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rd = reg0_o;
                3'd1: rd = reg1_o;
                3'd2: rd = reg2_o;
                3'd3: rd = reg3_o;
                3'd4: rd = reg4_i;
                3'd5: rd = reg5_i;
                3'd6: rd = reg6_i;
                default: rd = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            ptr    <= 8'h00;
            tx     <= 8'h00;
            dir    <= 1'b0;
            nack   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                shift <= 8'h00;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_PTR, S_WDATA: begin
                        if (cnt < 4'd8) begin
                            shift <= {shift[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end
                    end
                    S_RDATA: begin
                        if (cnt < 4'd8) cnt <= cnt + 4'd1;
                        else if (cnt == 4'd9) nack <= sda_f;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shift[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                dir   <= shift[0];
                                cnt   <= 4'd9;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (dir) begin
                                state <= S_RDATA;
                                sda_o <= rd[7];
                                tx    <= rd;
                            end else begin
                                state <= S_PTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_PTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= shift;
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WDATA;
                        end
                    end
                    S_WDATA: begin
                        if (cnt == 4'd8) begin
                            case (ptr)
                                8'd0: reg0_o <= shift;
                                8'd1: reg1_o <= shift;
                                8'd2: reg2_o <= shift;
                                8'd3: reg3_o <= shift;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_RDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            if (nack) begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end else begin
                                cnt   <= 4'd0;
                                sda_o <= rd[7];
                                tx    <= rd;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
