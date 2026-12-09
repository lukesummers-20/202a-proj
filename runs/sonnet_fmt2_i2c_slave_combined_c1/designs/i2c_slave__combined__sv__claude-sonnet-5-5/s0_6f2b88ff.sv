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
            if (s2 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd5) begin
                // 6 consecutive differing samples: accept the change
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
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_PTR  = 3'd2,
        S_DATA = 3'd3,
        S_ACK  = 3'd4,
        S_TX   = 3'd5,
        S_MACK = 3'd6
    } state_t;

    state_t state, nxt;

    logic scl_f, sda_f;
    logic scl_q, sda_q;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_c  = scl_f & scl_q & sda_q & ~sda_f;
    assign stop_c   = scl_f & scl_q & ~sda_q & sda_f;

    logic [7:0] shift;
    logic [3:0] cnt;
    logic [7:0] ptr;
    logic       mack;

    logic [7:0] rdata;
    always_comb begin
        rdata = 8'h00;
        case (ptr)
            8'd0: rdata = reg0_o;
            8'd1: rdata = reg1_o;
            8'd2: rdata = reg2_o;
            8'd3: rdata = reg3_o;
            8'd4: rdata = reg4_i;
            8'd5: rdata = reg5_i;
            8'd6: rdata = reg6_i;
            8'd7: rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            nxt    <= S_IDLE;
            sda_o  <= 1'b1;
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            shift  <= 8'h00;
            cnt    <= 4'd0;
            ptr    <= 8'h00;
            mack   <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_ADDR, S_PTR, S_DATA: begin
                        if (scl_rise) begin
                            if (cnt < 4'd8) begin
                                shift <= {shift[6:0], sda_f};
                                cnt   <= cnt + 4'd1;
                            end
                        end else if (scl_fall && cnt == 4'd8) begin
                            if (state == S_ADDR) begin
                                if (shift[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    state <= S_ACK;
                                    nxt   <= shift[0] ? S_TX : S_PTR;
                                end else begin
                                    state <= S_IDLE;
                                    sda_o <= 1'b1;
                                end
                            end else if (state == S_PTR) begin
                                ptr   <= shift;
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                nxt   <= S_DATA;
                            end else begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= shift;
                                        2'd1: reg1_o <= shift;
                                        2'd2: reg2_o <= shift;
                                        default: reg3_o <= shift;
                                    endcase
                                end
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                nxt   <= S_DATA;
                            end
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (nxt == S_TX) begin
                                shift <= rdata;
                                sda_o <= rdata[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_rise) begin
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                                cnt   <= 4'd0;
                            end else begin
                                shift <= {shift[6:0], 1'b0};
                                sda_o <= shift[6];
                            end
                        end
                    end
                    S_MACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end else if (scl_fall) begin
                            if (mack) begin
                                cnt   <= 4'd0;
                                shift <= rdata;
                                sda_o <= rdata[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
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
