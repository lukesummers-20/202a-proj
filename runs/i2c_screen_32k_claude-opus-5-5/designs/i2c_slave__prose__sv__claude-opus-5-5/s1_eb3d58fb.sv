module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic [1:0] sync;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            sync <= 2'b11;
            cnt  <= '0;
            dout <= 1'b1;
        end else begin
            sync <= {sync[0], din};
            if (sync[1] == dout) begin
                cnt <= '0;
            end else if (cnt == 3'd4) begin
                // 5 consecutive differing samples -> accept
                dout <= sync[1];
                cnt  <= '0;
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
    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACK_TX, S_TX, S_ACK_RX} state_t;
    typedef enum logic [1:0] {P_ADDR, P_PTR, P_DATA} phase_t;

    logic scl_f, sda_f, scl_d, sda_d;
    logic scl_rise, scl_fall, start_c, stop_c;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = ~sda_f & sda_d & scl_f & scl_d;
    assign stop_c   = sda_f & ~sda_d & scl_f & scl_d;

    state_t     state;
    phase_t     phase;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txreg;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;
    logic [7:0] rdata;

    always_comb begin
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
            phase  <= P_ADDR;
            bitcnt <= '0;
            shreg  <= '0;
            txreg  <= '0;
            ptr    <= '0;
            rw     <= 1'b0;
            mack   <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= '0;
            reg1_o <= '0;
            reg2_o <= '0;
            reg3_o <= '0;
        end else if (start_c) begin
            state  <= S_RX;
            phase  <= P_ADDR;
            bitcnt <= '0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                end
                S_RX: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        bitcnt <= '0;
                        case (phase)
                            P_ADDR: begin
                                if (shreg[7:1] == 7'h3C) begin
                                    rw    <= shreg[0];
                                    sda_o <= 1'b0;
                                    state <= S_ACK_TX;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                            P_PTR: begin
                                ptr   <= shreg;
                                sda_o <= 1'b0;
                                state <= S_ACK_TX;
                            end
                            default: begin
                                case (ptr)
                                    8'd0: reg0_o <= shreg;
                                    8'd1: reg1_o <= shreg;
                                    8'd2: reg2_o <= shreg;
                                    8'd3: reg3_o <= shreg;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_ACK_TX;
                            end
                        endcase
                    end
                end
                S_ACK_TX: begin
                    if (scl_fall) begin
                        bitcnt <= '0;
                        if (rw) begin
                            txreg <= rdata;
                            sda_o <= rdata[7];
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_RX;
                            phase <= (phase == P_ADDR) ? P_PTR : P_DATA;
                        end
                    end
                end
                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd7) begin
                            sda_o  <= 1'b1;
                            bitcnt <= '0;
                            state  <= S_ACK_RX;
                        end else begin
                            txreg  <= {txreg[6:0], 1'b0};
                            sda_o  <= txreg[6];
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end
                S_ACK_RX: begin
                    if (scl_rise) begin
                        mack <= ~sda_f;
                    end else if (scl_fall) begin
                        bitcnt <= '0;
                        if (mack) begin
                            txreg <= rdata;
                            sda_o <= rdata[7];
                            ptr   <= ptr + 8'd1;
                            state <= S_TX;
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
endmodule
