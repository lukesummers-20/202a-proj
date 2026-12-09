module i2c_glitch_filter (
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
                if (cnt == 3'd5) begin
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

    typedef enum logic [3:0] {
        S_IGN,
        S_ADDR,
        S_WPTR,
        S_WDATA,
        S_ACKS,
        S_ACKH,
        S_RD,
        S_RACK,
        S_RACK2
    } state_t;

    state_t state, after;

    logic scl_f, sda_f;
    logic scl_q, sda_q;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_c  = scl_f & scl_q & ~sda_f & sda_q;
    assign stop_c   = scl_f & scl_q & sda_f & ~sda_q;

    logic [7:0] r0, r1, r2, r3;
    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] ptr;
    logic [7:0] sh, tx;
    logic [3:0] cnt;

    logic [7:0] rx;
    assign rx = {sh[6:0], sda_f};

    logic [7:0] rd_byte;
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = r0;
            8'd1:    rd_byte = r1;
            8'd2:    rd_byte = r2;
            8'd3:    rd_byte = r3;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_q <= scl_f;
        sda_q <= sda_f;
        if (rst) begin
            scl_q <= 1'b1;
            sda_q <= 1'b1;
            state <= S_IGN;
            after <= S_IGN;
            sda_o <= 1'b1;
            r0    <= 8'h00;
            r1    <= 8'h00;
            r2    <= 8'h00;
            r3    <= 8'h00;
            ptr   <= 8'h00;
            sh    <= 8'h00;
            tx    <= 8'h00;
            cnt   <= 4'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
            end else if (stop_c) begin
                state <= S_IGN;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR: begin
                        sh <= rx;
                        if (cnt == 4'd7) begin
                            cnt <= 4'd0;
                            if (rx[7:1] == 7'h3C) begin
                                after <= rx[0] ? S_RD : S_WPTR;
                                state <= S_ACKS;
                            end else begin
                                state <= S_IGN;
                            end
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                    S_WPTR: begin
                        sh <= rx;
                        if (cnt == 4'd7) begin
                            cnt   <= 4'd0;
                            ptr   <= rx;
                            after <= S_WDATA;
                            state <= S_ACKS;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                    S_WDATA: begin
                        sh <= rx;
                        if (cnt == 4'd7) begin
                            cnt <= 4'd0;
                            case (ptr)
                                8'd0: r0 <= rx;
                                8'd1: r1 <= rx;
                                8'd2: r2 <= rx;
                                8'd3: r3 <= rx;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            after <= S_WDATA;
                            state <= S_ACKS;
                        end else begin
                            cnt <= cnt + 4'd1;
                        end
                    end
                    S_RD: begin
                        cnt <= cnt + 4'd1;
                    end
                    S_RACK: begin
                        if (!sda_f) state <= S_RACK2;
                        else        state <= S_IGN;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_IGN, S_ADDR: begin
                        sda_o <= 1'b1;
                    end
                    S_ACKS: begin
                        sda_o <= 1'b0;
                        state <= S_ACKH;
                    end
                    S_ACKH: begin
                        cnt <= 4'd0;
                        if (after == S_RD) begin
                            sda_o <= rd_byte[7];
                            tx    <= {rd_byte[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            state <= S_RD;
                        end else begin
                            sda_o <= 1'b1;
                            state <= after;
                        end
                    end
                    S_RD: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_RACK;
                            cnt   <= 4'd0;
                        end else begin
                            sda_o <= tx[7];
                            tx    <= {tx[6:0], 1'b0};
                        end
                    end
                    S_RACK2: begin
                        sda_o <= rd_byte[7];
                        tx    <= {rd_byte[6:0], 1'b0};
                        ptr   <= ptr + 8'd1;
                        cnt   <= 4'd0;
                        state <= S_RD;
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
