module i2c_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd4) begin
                    dout <= s2;
                    cnt  <= 3'd0;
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

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WR, S_RD} state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic [3:0] cnt;
    logic [7:0] shreg;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       got_ptr;
    logic       first;
    logic       ma;

    logic scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] rd_data;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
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

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            cnt     <= 4'd0;
            shreg   <= 8'h00;
            tx      <= 8'h00;
            ptr     <= 8'h00;
            got_ptr <= 1'b0;
            first   <= 1'b0;
            ma      <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= S_ADDR;
                cnt     <= 4'd0;
                sda_o   <= 1'b1;
                got_ptr <= 1'b0;
                first   <= 1'b0;
                ma      <= 1'b0;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
                cnt   <= 4'd0;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_WR: begin
                        if (cnt < 4'd8) begin
                            shreg <= {shreg[6:0], sda_f};
                            cnt   <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                        end
                    end
                    S_RD: begin
                        if (cnt < 4'd8) begin
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                            if (!first) ma <= ~sda_f;
                        end
                    end
                    default: begin
                    end
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o   <= 1'b0;
                                state   <= shreg[0] ? S_RD : S_WR;
                                first   <= 1'b1;
                                got_ptr <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_WR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            if (!got_ptr) begin
                                ptr     <= shreg;
                                got_ptr <= 1'b1;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0:    reg0_o <= shreg;
                                    8'd1:    reg1_o <= shreg;
                                    8'd2:    reg2_o <= shreg;
                                    8'd3:    reg3_o <= shreg;
                                    default: begin
                                    end
                                endcase
                            end
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_RD: begin
                        if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            first <= 1'b0;
                            if (first || ma) begin
                                tx    <= rd_data;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_data[7];
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt != 4'd0) begin
                            sda_o <= tx[~cnt[2:0]];
                        end
                    end
                    default: begin
                    end
                endcase
            end
        end
    end

endmodule
