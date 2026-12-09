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
        S_IDLE = 3'd0,  // waiting for START (or ignoring bus)
        S_RX   = 3'd1,  // receiving a byte
        S_ACKP = 3'd2,  // byte complete, decide ack, wait for scl fall
        S_ACKH = 3'd3,  // ack driven, wait for scl fall to release
        S_TXB  = 3'd4,  // transmitting a byte
        S_TXA  = 3'd5,  // waiting for master ack/nack
        S_TXL  = 3'd6   // loading next byte, wait for scl fall
    } state_t;

    state_t state;

    logic       f_scl, f_sda;
    logic       p_scl, p_sda;
    logic       start_ev, stop_ev, rise_ev, fall_ev;
    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [2:0] cnt;
    logic [7:0] ptr;
    logic       addr_phase;
    logic       is_read;
    logic       wr_first;
    logic       after_addr;
    logic [7:0] rd_val;

    // Glitch-filtered, synchronized inputs
    i2c_glitch_filter u_f_scl (.clk(clk), .rst(rst), .d(scl),   .q(f_scl));
    i2c_glitch_filter u_f_sda (.clk(clk), .rst(rst), .d(sda_i), .q(f_sda));

    always_comb begin
        start_ev = p_sda & ~f_sda & f_scl;
        stop_ev  = ~p_sda & f_sda & f_scl;
        rise_ev  = ~p_scl & f_scl;
        fall_ev  = p_scl & ~f_scl;
    end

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
        p_scl <= f_scl;
        p_sda <= f_sda;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            ptr        <= 8'd0;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
            sh         <= 8'd0;
            tx_sh      <= 8'd0;
            cnt        <= 3'd0;
            addr_phase <= 1'b0;
            is_read    <= 1'b0;
            wr_first   <= 1'b0;
            after_addr <= 1'b0;
            p_scl      <= 1'b1;
            p_sda      <= 1'b1;
        end else if (start_ev) begin
            state      <= S_RX;
            sda_o      <= 1'b1;
            cnt        <= 3'd0;
            addr_phase <= 1'b1;
            after_addr <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore bus until START
                end

                S_RX: begin
                    if (rise_ev) begin
                        sh  <= {sh[6:0], f_sda};
                        cnt <= cnt + 3'd1;
                        if (cnt == 3'd7) state <= S_ACKP;
                    end
                end

                S_ACKP: begin
                    if (fall_ev) begin
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (sh[7:1] == 7'h3C) begin
                                sda_o      <= 1'b0;
                                is_read    <= sh[0];
                                wr_first   <= 1'b1;
                                after_addr <= 1'b1;
                                state      <= S_ACKH;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o      <= 1'b0;
                            after_addr <= 1'b0;
                            state      <= S_ACKH;
                            if (wr_first) begin
                                ptr      <= sh;
                                wr_first <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                            end
                        end
                    end
                end

                S_ACKH: begin
                    if (fall_ev) begin
                        after_addr <= 1'b0;
                        if (after_addr && is_read) begin
                            sda_o <= rd_val[7];
                            tx_sh <= {rd_val[6:0], 1'b0};
                            ptr   <= ptr + 8'd1;
                            cnt   <= 3'd1;
                            state <= S_TXB;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= S_RX;
                        end
                    end
                end

                S_TXB: begin
                    if (fall_ev) begin
                        if (cnt == 3'd0 || cnt == 3'd0) begin
                            // placeholder, replaced below
                        end
                        if (cnt == 3'd0) begin
                            sda_o <= 1'b1;
                        end
                    end
                end

                S_TXA: begin
                    if (rise_ev) begin
                        if (!f_sda) begin
                            tx_sh <= rd_val;
                            ptr   <= ptr + 8'd1;
                            state <= S_TXL;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                S_TXL: begin
                    if (fall_ev) begin
                        sda_o <= tx_sh[7];
                        tx_sh <= {tx_sh[6:0], 1'b0};
                        cnt   <= 3'd1;
                        state <= S_TXB;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule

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
            cnt <= 3'd0;
            q   <= 1'b1;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule
