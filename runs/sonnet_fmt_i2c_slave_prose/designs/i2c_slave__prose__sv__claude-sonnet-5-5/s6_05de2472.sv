module i2c_filt (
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
        S_IDLE, S_RX, S_ACKW, S_ACK, S_TX, S_TXREL, S_MACK, S_MACKD
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR, K_PTR, K_DATA
    } kind_t;

    state_t state;
    kind_t  kind;

    logic scl_f, sda_f, scl_p, sda_p;
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [2:0] bitcnt;
    logic       is_read;

    i2c_filt u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] rdata;
    always_comb begin
        rdata = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rdata = reg0_o;
                3'd1: rdata = reg1_o;
                3'd2: rdata = reg2_o;
                3'd3: rdata = reg3_o;
                3'd4: rdata = reg4_i;
                3'd5: rdata = reg5_i;
                3'd6: rdata = reg6_i;
                default: rdata = reg7_i;
            endcase
        end
    end

    logic [7:0] rxbyte;
    assign rxbyte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            kind    <= K_ADDR;
            sda_o   <= 1'b1;
            ptr     <= 8'h00;
            shreg   <= 8'h00;
            txsh    <= 8'h00;
            bitcnt  <= 3'd0;
            is_read <= 1'b0;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state  <= S_RX;
                kind   <= K_ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: sda_o <= 1'b1;

                    S_RX: begin
                        if (scl_rise) begin
                            shreg <= rxbyte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                case (kind)
                                    K_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            is_read <= rxbyte[0];
                                            state   <= S_ACKW;
                                        end else begin
                                            state <= S_IDLE;
                                        end
                                    end
                                    K_PTR: begin
                                        ptr   <= rxbyte;
                                        state <= S_ACKW;
                                    end
                                    default: begin
                                        if (ptr[7:2] == 6'd0) begin
                                            case (ptr[1:0])
                                                2'd0: reg0_o <= rxbyte;
                                                2'd1: reg1_o <= rxbyte;
                                                2'd2: reg2_o <= rxbyte;
                                                default: reg3_o <= rxbyte;
                                            endcase
                                        end
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACKW;
                                    end
                                endcase
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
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
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            case (kind)
                                K_ADDR: begin
                                    if (is_read) begin
                                        txsh  <= rdata;
                                        sda_o <= rdata[7];
                                        state <= S_TX;
                                    end else begin
                                        kind  <= K_PTR;
                                        state <= S_RX;
                                    end
                                end
                                K_PTR: begin
                                    kind  <= K_DATA;
                                    state <= S_RX;
                                end
                                default: state <= S_RX;
                            endcase
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                ptr    <= ptr + 8'd1;
                                state  <= S_TXREL;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end else if (scl_fall) begin
                            sda_o <= txsh[6];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end

                    S_TXREL: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_MACK;
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            if (sda_f) state <= S_IDLE;
                            else       state <= S_MACKD;
                        end
                    end

                    S_MACKD: begin
                        if (scl_fall) begin
                            txsh   <= rdata;
                            sda_o  <= rdata[7];
                            bitcnt <= 3'd0;
                            state  <= S_TX;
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
