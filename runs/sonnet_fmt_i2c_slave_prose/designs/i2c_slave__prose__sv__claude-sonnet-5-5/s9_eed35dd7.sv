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

    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_RX_END,
        S_ACK,
        S_TX,
        S_RXACK,
        S_RXACK_H
    } state_t;

    typedef enum logic [1:0] {
        P_ADDR,
        P_PTR,
        P_DATA,
        P_READ
    } phase_t;

    state_t     state;
    phase_t     phase;
    logic [3:0] cnt;
    logic [7:0] shift;
    logic [7:0] tx_shift;
    logic [7:0] ptr;

    logic scl_f, sda_f, scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic rise, fall, start_c, stop_c;
    assign rise    = scl_f & ~scl_p;
    assign fall    = ~scl_f & scl_p;
    assign start_c = scl_f & sda_p & ~sda_f;
    assign stop_c  = scl_f & ~sda_p & sda_f;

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
            state    <= S_IDLE;
            phase    <= P_ADDR;
            cnt      <= 4'd0;
            shift    <= 8'h00;
            tx_shift <= 8'h00;
            ptr      <= 8'h00;
            sda_o    <= 1'b1;
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state <= S_RX;
                phase <= P_ADDR;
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

                    S_RX: begin
                        if (rise) begin
                            shift <= {shift[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                state <= S_RX_END;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RX_END: begin
                        if (fall) begin
                            case (phase)
                                P_ADDR: begin
                                    if (shift[7:1] == 7'h1E) begin
                                        state <= S_ACK;
                                        sda_o <= 1'b0;
                                        phase <= shift[0] ? P_READ : P_PTR;
                                    end else begin
                                        state <= S_IDLE;
                                        sda_o <= 1'b1;
                                    end
                                end
                                P_PTR: begin
                                    ptr   <= shift;
                                    phase <= P_DATA;
                                    state <= S_ACK;
                                    sda_o <= 1'b0;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: reg0_o <= shift;
                                        8'd1: reg1_o <= shift;
                                        8'd2: reg2_o <= shift;
                                        8'd3: reg3_o <= shift;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    state <= S_ACK;
                                    sda_o <= 1'b0;
                                end
                            endcase
                        end
                    end

                    S_ACK: begin
                        if (fall) begin
                            cnt <= 4'd0;
                            if (phase == P_READ) begin
                                tx_shift <= rdata;
                                sda_o    <= rdata[7];
                                ptr      <= ptr + 8'd1;
                                state    <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (fall) begin
                            if (cnt == 4'd7) begin
                                sda_o <= 1'b1;
                                state <= S_RXACK;
                            end else begin
                                sda_o    <= tx_shift[6];
                                tx_shift <= {tx_shift[6:0], 1'b0};
                                cnt      <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RXACK: begin
                        sda_o <= 1'b1;
                        if (rise) begin
                            if (sda_f == 1'b0) state <= S_RXACK_H;
                            else               state <= S_IDLE;
                        end
                    end

                    S_RXACK_H: begin
                        if (fall) begin
                            cnt      <= 4'd0;
                            tx_shift <= rdata;
                            sda_o    <= rdata[7];
                            ptr      <= ptr + 8'd1;
                            state    <= S_TX;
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
