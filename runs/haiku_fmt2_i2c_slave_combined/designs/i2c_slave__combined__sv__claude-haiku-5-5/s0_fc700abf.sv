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
        ST_IDLE,
        ST_RX,
        ST_ACKDRV,
        ST_ACKHOLD,
        ST_TX,
        ST_TXACK
    } state_t;

    state_t state;

    // ---------------- glitch filter / synchronizer ----------------
    logic [1:0] scl_s, sda_s;
    logic       scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_prev, sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s    <= 2'b11;
            sda_s    <= 2'b11;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_cnt  <= '0;
            sda_cnt  <= '0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_s <= {scl_s[0], scl};
            sda_s <= {sda_s[0], sda_i};

            // A change is accepted only after 5 consecutive differing samples
            if (scl_s[1] != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s[1];
                    scl_cnt <= '0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= '0;
            end

            if (sda_s[1] != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s[1];
                    sda_cnt <= '0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= '0;
            end

            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    assign scl_rise = scl_f & ~scl_prev;
    assign scl_fall = ~scl_f & scl_prev;
    assign start_ev = ~sda_f & sda_prev & scl_f;
    assign stop_ev  = sda_f & ~sda_prev & scl_f;

    // ---------------- protocol state ----------------
    logic [3:0] bitcnt;
    logic [7:0] rx_sr;
    logic [7:0] tx_sr;
    logic [7:0] ptr;
    logic       addr_phase;
    logic       is_ptr;
    logic       rw;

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

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= ST_IDLE;
            sda_o      <= 1'b1;
            bitcnt     <= '0;
            rx_sr      <= '0;
            tx_sr      <= '0;
            ptr        <= '0;
            addr_phase <= 1'b0;
            is_ptr     <= 1'b0;
            rw         <= 1'b0;
            reg0_o     <= '0;
            reg1_o     <= '0;
            reg2_o     <= '0;
            reg3_o     <= '0;
        end else if (start_ev) begin
            state      <= ST_RX;
            sda_o      <= 1'b1;
            bitcnt     <= '0;
            addr_phase <= 1'b1;
            is_ptr     <= 1'b0;
        end else if (stop_ev) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    // ignore everything until the next START
                end

                ST_RX: begin
                    if (scl_rise) begin
                        rx_sr <= {rx_sr[6:0], sda_f};
                        if (bitcnt == 4'd7) begin
                            state  <= ST_ACKDRV;
                            bitcnt <= '0;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                ST_ACKDRV: begin
                    if (scl_fall) begin
                        if (addr_phase) begin
                            if (rx_sr[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= rx_sr[0];
                                state <= ST_ACKHOLD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= ST_ACKHOLD;
                        end
                    end
                end

                ST_ACKHOLD: begin
                    if (scl_fall) begin
                        sda_o  <= 1'b1;
                        bitcnt <= '0;
                        if (addr_phase) begin
                            addr_phase <= 1'b0;
                            if (rw) begin
                                // read transfer: send first byte now
                                state  <= ST_TX;
                                tx_sr  <= rd_data;
                                sda_o  <= rd_data[7];
                                ptr    <= ptr + 8'd1;
                            end else begin
                                // write transfer: next byte is the pointer
                                is_ptr <= 1'b1;
                                state  <= ST_RX;
                            end
                        end else begin
                            state <= ST_RX;
                            if (is_ptr) begin
                                ptr    <= rx_sr;
                                is_ptr <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= rx_sr;
                                    8'd1: reg1_o <= rx_sr;
                                    8'd2: reg2_o <= rx_sr;
                                    8'd3: reg3_o <= rx_sr;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            // load next byte (after master ACK)
                            sda_o  <= rd_data[7];
                            tx_sr  <= rd_data;
                            bitcnt <= '0;
                            ptr    <= ptr + 8'd1;
                        end else if (bitcnt == 4'd7) begin
                            // last bit done: release line, wait for master ACK/NACK
                            sda_o  <= 1'b1;
                            bitcnt <= '0;
                            state  <= ST_TXACK;
                        end else begin
                            sda_o  <= tx_sr[6];
                            tx_sr  <= tx_sr << 1;
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                ST_TXACK: begin
                    if (scl_rise) begin
                        if (sda_f) begin
                            // master NACK: stop sending until next START
                            state <= ST_IDLE;
                        end else begin
                            state  <= ST_TX;
                            bitcnt <= 4'd8;
                        end
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end

endmodule
