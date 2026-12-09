module i2c_filt (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s0, s1;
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
            end else if (cnt == 3'd5) begin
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

    typedef enum logic [2:0] {
        S_IGNORE  = 3'd0,
        S_ADDR    = 3'd1,
        S_WPTR    = 3'd2,
        S_WDATA   = 3'd3,
        S_TXSTART = 3'd4,
        S_TXDATA  = 3'd5
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] ptr;
    logic [7:0] rd;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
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
            state  <= S_IGNORE;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            sh     <= 8'h00;
            ptr    <= 8'h00;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGNORE;
                sda_o <= 1'b1;
                cnt   <= 4'd0;
            end else if (scl_rise) begin
                if (state != S_IGNORE) begin
                    if ((state == S_ADDR || state == S_WPTR || state == S_WDATA) && cnt < 4'd8)
                        sh <= {sh[6:0], sda_f};
                    if (state == S_TXDATA && cnt == 4'd8 && sda_f)
                        state <= S_IGNORE;
                    if (cnt < 4'd9)
                        cnt <= cnt + 4'd1;
                end
            end else if (scl_fall) begin
                case (state)
                    S_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= sh[0] ? S_TXSTART : S_WPTR;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGNORE;
                            end
                        end
                    end
                    S_WPTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            state <= S_WDATA;
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            ptr   <= ptr + 8'd1;
                            case (ptr)
                                8'd0:    reg0_o <= sh;
                                8'd1:    reg1_o <= sh;
                                8'd2:    reg2_o <= sh;
                                8'd3:    reg3_o <= sh;
                                default: ;
                            endcase
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    S_TXSTART: begin
                        if (cnt == 4'd9) begin
                            sh    <= rd;
                            sda_o <= rd[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
                            state <= S_TXDATA;
                        end
                    end
                    S_TXDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= sh[7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            sh    <= rd;
                            sda_o <= rd[7];
                            ptr   <= ptr + 8'd1;
                            cnt   <= 4'd0;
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
