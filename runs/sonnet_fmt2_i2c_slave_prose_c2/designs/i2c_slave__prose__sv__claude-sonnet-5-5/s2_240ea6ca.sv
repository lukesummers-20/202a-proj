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
        M_IDLE  = 3'd0,
        M_ADDR  = 3'd1,
        M_PTR   = 3'd2,
        M_WDATA = 3'd3,
        M_RDATA = 3'd4
    } mode_t;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    mode_t      mode;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       rd_ack;

    logic [7:0] r0, r1, r2, r3;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0:    rd_val = r0;
            8'd1:    rd_val = r1;
            8'd2:    rd_val = r2;
            8'd3:    rd_val = r3;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    logic rise, fall, start_c, stop_c;
    assign rise    = scl_f & ~scl_p;
    assign fall    = ~scl_f & scl_p;
    assign start_c = scl_f & sda_p & ~sda_f;
    assign stop_c  = scl_f & ~sda_p & sda_f;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            mode   <= M_IDLE;
            cnt    <= 4'd0;
            sh     <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            rd_ack <= 1'b0;
            sda_o  <= 1'b1;
            r0     <= 8'h00;
            r1     <= 8'h00;
            r2     <= 8'h00;
            r3     <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                mode  <= M_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                mode  <= M_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (rise) begin
                if (mode != M_IDLE) begin
                    if (cnt < 4'd8) begin
                        cnt <= cnt + 4'd1;
                        if (mode != M_RDATA)
                            sh <= {sh[6:0], sda_f};
                    end else if (cnt == 4'd9) begin
                        if (mode == M_RDATA)
                            rd_ack <= ~sda_f;
                    end
                end
            end else if (fall) begin
                case (mode)
                    M_IDLE: begin
                        sda_o <= 1'b1;
                    end
                    M_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= sh[0];
                                cnt   <= 4'd9;
                            end else begin
                                sda_o <= 1'b1;
                                mode  <= M_IDLE;
                                cnt   <= 4'd0;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (rw) begin
                                mode  <= M_RDATA;
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                            end else begin
                                mode  <= M_PTR;
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    M_PTR: begin
                        if (cnt == 4'd8) begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            mode  <= M_WDATA;
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                    M_WDATA: begin
                        if (cnt == 4'd8) begin
                            case (ptr)
                                8'd0: r0 <= sh;
                                8'd1: r1 <= sh;
                                8'd2: r2 <= sh;
                                8'd3: r3 <= sh;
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
                    M_RDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd9;
                        end else if (cnt == 4'd9) begin
                            if (rd_ack) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 4'd0;
                            end else begin
                                mode  <= M_IDLE;
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                            end
                        end else if (cnt != 4'd0) begin
                            sda_o <= tx[3'd7 - cnt[2:0]];
                        end
                    end
                    default: begin
                        mode  <= M_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
