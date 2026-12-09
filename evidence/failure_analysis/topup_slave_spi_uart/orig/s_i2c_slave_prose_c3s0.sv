module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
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

    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_PTR,
        S_WDATA,
        S_ACK_PRE,
        S_ACK,
        S_TX,
        S_MACK
    } state_t;

    state_t state, nxt;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_c, stop_c;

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

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [2:0] bitcnt;
    logic       mnack;

    logic [7:0] byte_in;
    assign byte_in = {shift[6:0], sda_f};

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            nxt    <= S_IDLE;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
            ptr    <= 8'h00;
            shift  <= 8'h00;
            bitcnt <= 3'd0;
            mnack  <= 1'b0;
        end else begin
            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_PTR, S_WDATA: begin
                        if (scl_rise) begin
                            shift <= byte_in;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (state)
                                    S_ADDR: begin
                                        if (byte_in[7:1] == 7'h1E) begin
                                            nxt   <= byte_in[0] ? S_TX : S_PTR;
                                            state <= S_ACK_PRE;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    S_PTR: begin
                                        ptr   <= byte_in;
                                        nxt   <= S_WDATA;
                                        state <= S_ACK_PRE;
                                    end
                                    default: begin
                                        if (ptr[7:2] == 6'd0) begin
                                            case (ptr[1:0])
                                                2'd0: reg0_o <= byte_in;
                                                2'd1: reg1_o <= byte_in;
                                                2'd2: reg2_o <= byte_in;
                                                default: reg3_o <= byte_in;
                                            endcase
                                        end
                                        ptr   <= ptr + 8'd1;
                                        nxt   <= S_WDATA;
                                        state <= S_ACK_PRE;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    S_ACK_PRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (nxt == S_TX) begin
                                sda_o <= rdata[7];
                                shift <= rdata;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o  <= 1'b1;
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                state  <= S_MACK;
                            end else begin
                                sda_o  <= shift[6];
                                shift  <= {shift[6:0], 1'b0};
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            mnack <= sda_f;
                        end
                        if (scl_fall) begin
                            if (!mnack) begin
                                sda_o  <= rdata[7];
                                shift  <= rdata;
                                bitcnt <= 3'd0;
                                state  <= S_TX;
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
