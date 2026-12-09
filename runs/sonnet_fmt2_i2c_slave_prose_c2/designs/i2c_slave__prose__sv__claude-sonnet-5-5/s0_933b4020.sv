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

    typedef enum logic [3:0] {
        IDLE,
        RX_ADDR,
        RX_PTR,
        RX_DATA,
        ACK_SETUP,
        ACK_HOLD,
        TX,
        MACK
    } state_t;

    state_t state, nxt;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic rise, fall, start, stop;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    assign rise  = scl_f & ~scl_p;
    assign fall  = ~scl_f & scl_p;
    assign start = scl_f & sda_p & ~sda_f;
    assign stop  = scl_f & ~sda_p & sda_f;

    logic [7:0] ptr;
    logic [7:0] txbyte;
    logic [7:0] rxbyte;
    logic [6:0] shreg;
    logic [3:0] bitcnt;
    logic       mack;
    logic [7:0] rdval;

    assign rxbyte = {shreg, sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            nxt    <= IDLE;
            sda_o  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            ptr    <= 8'd0;
            txbyte <= 8'd0;
            shreg  <= 7'd0;
            bitcnt <= 4'd0;
            mack   <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start) begin
                state  <= RX_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        sda_o <= 1'b1;
                    end

                    RX_ADDR, RX_PTR, RX_DATA: begin
                        if (rise) begin
                            shreg <= rxbyte[6:0];
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                case (state)
                                    RX_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            state <= ACK_SETUP;
                                            nxt   <= rxbyte[0] ? TX : RX_PTR;
                                        end else begin
                                            state <= IDLE;
                                        end
                                    end
                                    RX_PTR: begin
                                        ptr   <= rxbyte;
                                        state <= ACK_SETUP;
                                        nxt   <= RX_DATA;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rxbyte;
                                            8'd1: reg1_o <= rxbyte;
                                            8'd2: reg2_o <= rxbyte;
                                            8'd3: reg3_o <= rxbyte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= ACK_SETUP;
                                        nxt   <= RX_DATA;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    ACK_SETUP: begin
                        if (fall) begin
                            sda_o <= 1'b0;
                            state <= ACK_HOLD;
                        end
                    end

                    ACK_HOLD: begin
                        if (fall) begin
                            bitcnt <= 4'd0;
                            if (nxt == TX) begin
                                txbyte <= rdval;
                                sda_o  <= rdval[7];
                                ptr    <= ptr + 8'd1;
                                state  <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= nxt;
                            end
                        end
                    end

                    TX: begin
                        if (rise) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else if (fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= MACK;
                            end else begin
                                sda_o <= txbyte[~bitcnt[2:0]];
                            end
                        end
                    end

                    MACK: begin
                        if (rise) begin
                            mack <= ~sda_f;
                        end else if (fall) begin
                            if (mack) begin
                                txbyte <= rdval;
                                sda_o  <= rdval[7];
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd0;
                                state  <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
