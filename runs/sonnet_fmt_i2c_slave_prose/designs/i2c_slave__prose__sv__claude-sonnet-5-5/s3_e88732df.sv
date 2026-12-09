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

    // ---------------- input filters ----------------
    logic scl_f, sda_f, scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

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
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    // ---------------- FSM ----------------
    typedef enum logic [3:0] {
        S_IGN,
        S_ADDR,
        S_ADDR_END,
        S_ADDR_ACK,
        S_PTR,
        S_PTR_END,
        S_PTR_ACK,
        S_WDATA,
        S_WDATA_END,
        S_WDATA_ACK,
        S_RDATA,
        S_RACK
    } state_t;

    state_t     state;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;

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
            state  <= S_IGN;
            cnt    <= 4'd0;
            sh     <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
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
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGN: begin
                        sda_o <= 1'b1;
                    end

                    // ---- address byte ----
                    S_ADDR: begin
                        if (scl_rise) begin
                            sh <= {sh[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_ADDR_END;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_ADDR_END: begin
                        if (scl_fall) begin
                            if (sh[7:1] == 7'h1E) begin   // 0x3C
                                sda_o <= 1'b0;
                                rw    <= sh[0];
                                state <= S_ADDR_ACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                    end
                    S_ADDR_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd1;
                            if (rw) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_PTR;
                            end
                        end
                    end

                    // ---- pointer byte ----
                    S_PTR: begin
                        if (scl_rise) begin
                            sh <= {sh[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_PTR_END;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_PTR_END: begin
                        if (scl_fall) begin
                            ptr   <= sh;
                            sda_o <= 1'b0;
                            state <= S_PTR_ACK;
                        end
                    end
                    S_PTR_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WDATA;
                        end
                    end

                    // ---- write data bytes ----
                    S_WDATA: begin
                        if (scl_rise) begin
                            sh <= {sh[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                state <= S_WDATA_END;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    S_WDATA_END: begin
                        if (scl_fall) begin
                            case (ptr)
                                8'd0:    reg0_o <= sh;
                                8'd1:    reg1_o <= sh;
                                8'd2:    reg2_o <= sh;
                                8'd3:    reg3_o <= sh;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                            state <= S_WDATA_ACK;
                        end
                    end
                    S_WDATA_ACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_WDATA;
                        end
                    end

                    // ---- read data bytes ----
                    S_RDATA: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                mack  <= 1'b0;
                                state <= S_RACK;
                            end else begin
                                sda_o <= tx[3'(~cnt[2:0])];
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end
                    S_RACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end
                        if (scl_fall) begin
                            if (mack) begin
                                tx    <= rd_val;
                                sda_o <= rd_val[7];
                                cnt   <= 4'd1;
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                    end

                    default: begin
                        state <= S_IGN;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule

// Synchronizer plus glitch filter: output changes only after the input has
// differed from the output for 5 consecutive clk samples.
module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] c;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            c    <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                c <= 3'd0;
            end else if (c == 3'd4) begin
                dout <= s2;
                c    <= 3'd0;
            end else begin
                c <= c + 3'd1;
            end
        end
    end
endmodule
