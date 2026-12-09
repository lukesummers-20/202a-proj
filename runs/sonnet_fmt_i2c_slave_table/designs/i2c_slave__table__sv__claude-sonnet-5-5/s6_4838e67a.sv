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
            end else if (cnt == 3'd5) begin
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
        S_RX,
        S_ACK_WAIT,
        S_ACK_DRV,
        S_TX,
        S_TXREL,
        S_MACK,
        S_MACKW
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = ~sda_f & sda_p & scl_f;
    assign stop_c   = sda_f & ~sda_p & scl_f;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [2:0] bitcnt;
    logic       is_addr, rw, wfirst, ackflag;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    logic [7:0] full_byte;
    assign full_byte = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            state   <= S_IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            shreg   <= 8'h00;
            txsh    <= 8'h00;
            bitcnt  <= 3'd0;
            is_addr <= 1'b0;
            rw      <= 1'b0;
            wfirst  <= 1'b0;
            ackflag <= 1'b0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state   <= S_RX;
                bitcnt  <= 3'd0;
                is_addr <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            shreg  <= full_byte;
                            bitcnt <= bitcnt + 3'd1;
                            if (bitcnt == 3'd7) begin
                                state <= S_ACK_WAIT;
                                if (is_addr) begin
                                    is_addr <= 1'b0;
                                    if (full_byte[7:1] == 7'h3C) begin
                                        ackflag <= 1'b1;
                                        rw      <= full_byte[0];
                                        wfirst  <= 1'b1;
                                    end else begin
                                        ackflag <= 1'b0;
                                    end
                                end else begin
                                    ackflag <= 1'b1;
                                    if (wfirst) begin
                                        ptr    <= full_byte;
                                        wfirst <= 1'b0;
                                    end else begin
                                        if (ptr[7:2] == 6'd0) begin
                                            case (ptr[1:0])
                                                2'd0: reg0_o <= full_byte;
                                                2'd1: reg1_o <= full_byte;
                                                2'd2: reg2_o <= full_byte;
                                                default: reg3_o <= full_byte;
                                            endcase
                                        end
                                        ptr <= ptr + 8'd1;
                                    end
                                end
                            end
                        end
                    end

                    S_ACK_WAIT: begin
                        if (scl_fall) begin
                            if (ackflag) begin
                                sda_o <= 1'b0;
                                state <= S_ACK_DRV;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ACK_DRV: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (rw) begin
                                sda_o <= rd_data[7];
                                txsh  <= {rd_data[6:0], 1'b0};
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            if (bitcnt == 3'd7) begin
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 3'd0;
                                state  <= S_TXREL;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end else if (scl_fall) begin
                            sda_o <= txsh[7];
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
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (!sda_f) state <= S_MACKW;
                            else        state <= S_IDLE;
                        end
                    end

                    S_MACKW: begin
                        if (scl_fall) begin
                            sda_o  <= rd_data[7];
                            txsh   <= {rd_data[6:0], 1'b0};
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
