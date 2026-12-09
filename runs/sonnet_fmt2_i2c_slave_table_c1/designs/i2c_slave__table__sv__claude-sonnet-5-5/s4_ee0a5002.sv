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
        ST_IGN  = 3'd0,
        ST_RX   = 3'd1,
        ST_ACKW = 3'd2,
        ST_ACK  = 3'd3,
        ST_TX   = 3'd4,
        ST_MACK = 3'd5,
        ST_MACKD= 3'd6
    } state_t;

    typedef enum logic [1:0] {
        PH_ADDR = 2'd0,
        PH_PTR  = 2'd1,
        PH_DATA = 2'd2
    } phase_t;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    state_t     state;
    phase_t     phase;
    logic [2:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] txsh;
    logic [7:0] ptr;
    logic       go_tx;
    logic       sda_q;

    assign sda_o = sda_q;

    logic [7:0] rd_byte;
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    logic [7:0] rx_byte;
    assign rx_byte = {shift[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            state  <= ST_IGN;
            phase  <= PH_ADDR;
            bitcnt <= 3'd0;
            shift  <= 8'h00;
            txsh   <= 8'h00;
            ptr    <= 8'h00;
            go_tx  <= 1'b0;
            sda_q  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state  <= ST_RX;
                phase  <= PH_ADDR;
                bitcnt <= 3'd0;
                sda_q  <= 1'b1;
                go_tx  <= 1'b0;
            end else if (stop_c) begin
                state <= ST_IGN;
                sda_q <= 1'b1;
            end else begin
                case (state)
                    ST_RX: begin
                        if (scl_rise) begin
                            shift <= rx_byte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (phase)
                                    PH_ADDR: begin
                                        if (rx_byte[7:1] == 7'h3C) begin
                                            go_tx <= rx_byte[0];
                                            phase <= PH_PTR;
                                            state <= ST_ACKW;
                                        end else begin
                                            state <= ST_IGN;
                                        end
                                    end
                                    PH_PTR: begin
                                        ptr   <= rx_byte;
                                        phase <= PH_DATA;
                                        state <= ST_ACKW;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rx_byte;
                                            8'd1: reg1_o <= rx_byte;
                                            8'd2: reg2_o <= rx_byte;
                                            8'd3: reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= ST_ACKW;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    ST_ACKW: begin
                        if (scl_fall) begin
                            sda_q <= 1'b0;
                            state <= ST_ACK;
                        end
                    end

                    ST_ACK: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (go_tx) begin
                                go_tx <= 1'b0;
                                txsh  <= rd_byte;
                                sda_q <= rd_byte[7];
                                ptr   <= ptr + 8'd1;
                                state <= ST_TX;
                            end else begin
                                sda_q <= 1'b1;
                                state <= ST_RX;
                            end
                        end
                    end

                    ST_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_q <= 1'b1;
                                state <= ST_MACK;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                txsh   <= {txsh[6:0], 1'b0};
                                sda_q  <= txsh[6];
                            end
                        end
                    end

                    ST_MACK: begin
                        if (scl_rise) begin
                            if (sda_f == 1'b0) state <= ST_MACKD;
                            else               state <= ST_IGN;
                        end
                    end

                    ST_MACKD: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            txsh   <= rd_byte;
                            sda_q  <= rd_byte[7];
                            ptr    <= ptr + 8'd1;
                            state  <= ST_TX;
                        end
                    end

                    default: begin
                        sda_q <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
