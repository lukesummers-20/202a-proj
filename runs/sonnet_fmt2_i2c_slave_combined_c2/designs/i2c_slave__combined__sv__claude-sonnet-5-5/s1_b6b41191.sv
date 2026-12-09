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
            cnt  <= 3'd0;
            dout <= 1'b1;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= s2;
                cnt  <= 3'd0;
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
        S_IDLE,
        S_ADDR,
        S_WPTR,
        S_WDATA,
        S_RDATA,
        S_ACKW,
        S_ACK,
        S_RACK
    } state_t;

    state_t state, nxt;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [7:0] ptr;
    logic [7:0] shift;
    logic [7:0] txs;
    logic [3:0] cnt;
    logic [7:0] regs0, regs1, regs2, regs3;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    assign reg0_o = regs0;
    assign reg1_o = regs1;
    assign reg2_o = regs2;
    assign reg3_o = regs3;

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] rx;
    assign rx = {shift[6:0], sda_f};

    logic [7:0] rdbyte;
    always_comb begin
        rdbyte = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rdbyte = regs0;
                3'd1: rdbyte = regs1;
                3'd2: rdbyte = regs2;
                3'd3: rdbyte = regs3;
                3'd4: rdbyte = reg4_i;
                3'd5: rdbyte = reg5_i;
                3'd6: rdbyte = reg6_i;
                default: rdbyte = reg7_i;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            nxt   <= S_IDLE;
            sda_o <= 1'b1;
            scl_p <= 1'b1;
            sda_p <= 1'b1;
            cnt   <= 4'd0;
            shift <= 8'h00;
            txs   <= 8'h00;
            ptr   <= 8'h00;
            regs0 <= 8'h00;
            regs1 <= 8'h00;
            regs2 <= 8'h00;
            regs3 <= 8'h00;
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
                        if (scl_rise) begin
                            shift <= rx;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                if (rx[7:1] == 7'h3C) begin
                                    state <= S_ACKW;
                                    nxt   <= rx[0] ? S_RDATA : S_WPTR;
                                end else begin
                                    state <= S_IDLE;
                                end
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_WPTR: begin
                        if (scl_rise) begin
                            shift <= rx;
                            if (cnt == 4'd7) begin
                                cnt   <= 4'd0;
                                ptr   <= rx;
                                state <= S_ACKW;
                                nxt   <= S_WDATA;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_WDATA: begin
                        if (scl_rise) begin
                            shift <= rx;
                            if (cnt == 4'd7) begin
                                cnt <= 4'd0;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: regs0 <= rx;
                                        2'd1: regs1 <= rx;
                                        2'd2: regs2 <= rx;
                                        default: regs3 <= rx;
                                    endcase
                                end
                                ptr   <= ptr + 8'd1;
                                state <= S_ACKW;
                                nxt   <= S_WDATA;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_ACKW: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (nxt == S_RDATA) begin
                                sda_o <= rdbyte[7];
                                txs   <= {rdbyte[6:0], 1'b0};
                                cnt   <= 4'd1;
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= nxt;
                            end
                        end
                    end

                    S_RDATA: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                state <= S_RACK;
                            end else begin
                                sda_o <= txs[7];
                                txs   <= {txs[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            if (!sda_f) begin
                                state <= S_ACK;
                                nxt   <= S_RDATA;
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
