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
            end else if (cnt == 3'd6) begin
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
    typedef enum logic [2:0] {S_IDLE, S_RX, S_RX_ACK, S_TX, S_TX_ACK} state_t;
    typedef enum logic [1:0] {B_ADDR, B_PTR, B_DATA} btype_t;

    localparam logic [6:0] DEV_ADDR = 7'h3C;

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

    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = scl_f & scl_d & sda_d & ~sda_f;
        stop_c   = scl_f & scl_d & ~sda_d & sda_f;
    end

    state_t     state;
    btype_t     btype;
    logic [3:0] bitcnt;
    logic [7:0] rxsh, txsh, ptr;
    logic       rw, mack;
    logic [7:0] rd_val;

    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            btype  <= B_ADDR;
            bitcnt <= '0;
            rxsh   <= '0;
            txsh   <= '0;
            ptr    <= '0;
            rw     <= 1'b0;
            mack   <= 1'b1;
            sda_o  <= 1'b1;
            reg0_o <= '0;
            reg1_o <= '0;
            reg2_o <= '0;
            reg3_o <= '0;
        end else if (start_c) begin
            state  <= S_RX;
            btype  <= B_ADDR;
            bitcnt <= '0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: sda_o <= 1'b1;

                S_RX: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        rxsh   <= {rxsh[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        case (btype)
                            B_ADDR: begin
                                if (rxsh[7:1] == DEV_ADDR) begin
                                    rw    <= rxsh[0];
                                    sda_o <= 1'b0;
                                    state <= S_RX_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end
                            B_PTR: begin
                                ptr   <= rxsh;
                                btype <= B_DATA;
                                sda_o <= 1'b0;
                                state <= S_RX_ACK;
                            end
                            default: begin
                                case (ptr)
                                    8'd0: reg0_o <= rxsh;
                                    8'd1: reg1_o <= rxsh;
                                    8'd2: reg2_o <= rxsh;
                                    8'd3: reg3_o <= rxsh;
                                    default: ;
                                endcase
                                ptr   <= ptr + 8'd1;
                                sda_o <= 1'b0;
                                state <= S_RX_ACK;
                            end
                        endcase
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        bitcnt <= '0;
                        if (btype == B_ADDR && rw) begin
                            txsh  <= rd_val;
                            sda_o <= rd_val[7];
                            state <= S_TX;
                        end else begin
                            if (btype == B_ADDR) btype <= B_PTR;
                            sda_o <= 1'b1;
                            state <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd7) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= S_TX_ACK;
                        end else begin
                            txsh   <= {txsh[6:0], 1'b0};
                            sda_o  <= txsh[6];
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        mack <= sda_f;
                    end else if (scl_fall) begin
                        bitcnt <= '0;
                        if (!mack) begin
                            txsh  <= rd_val;
                            sda_o <= rd_val[7];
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
