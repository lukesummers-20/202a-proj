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
        ST_IDLE,     // waiting for START (or ignoring bus)
        ST_RX,       // receiving a byte from master (address or data)
        ST_RX_ACKD,  // 8 bits received, waiting for fall to drive ack
        ST_RX_ACK,   // driving ack (or addr-phase release), waiting for end of ack
        ST_TX,       // sending a byte to master
        ST_TX_ACK    // released, sampling master's ack bit
    } state_t;

    state_t state;

    // Input glitch filters (pulses of <=4 clk cycles are rejected)
    logic [4:0] scl_hist, sda_hist;
    logic       scl_f, sda_f, scl_d, sda_d;

    logic       scl_rise, scl_fall, start_ev, stop_ev;

    logic [2:0] bitcnt;
    logic [7:0] shreg, byte_buf, tx_byte, ptr;
    logic       cur_is_addr, first, m_ack;
    logic [7:0] r0, r1, r2, r3;

    logic       addr_match, rw_bit;
    logic [7:0] ptr_p1;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    function automatic logic [7:0] rd_val(input logic [7:0] p);
        case (p)
            8'd0:    rd_val = r0;
            8'd1:    rd_val = r1;
            8'd2:    rd_val = r2;
            8'd3:    rd_val = r3;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    endfunction

    always_comb begin
        scl_rise   = scl_f & ~scl_d;
        scl_fall   = ~scl_f & scl_d;
        start_ev   = scl_f & sda_d & ~sda_f;
        stop_ev    = scl_f & ~sda_d & sda_f;
        addr_match = (byte_buf[7:1] == 7'h3C);
        rw_bit     = byte_buf[0];
        ptr_p1     = ptr + 8'd1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_hist   <= '1;
            sda_hist   <= '1;
            scl_f      <= 1'b1;
            sda_f      <= 1'b1;
            scl_d      <= 1'b1;
            sda_d      <= 1'b1;
            state      <= ST_IDLE;
            sda_o      <= 1'b1;
            bitcnt     <= 3'd0;
            shreg      <= 8'h00;
            byte_buf   <= 8'h00;
            tx_byte    <= 8'h00;
            ptr        <= 8'h00;
            cur_is_addr <= 1'b0;
            first      <= 1'b0;
            m_ack      <= 1'b0;
            r0         <= 8'h00;
            r1         <= 8'h00;
            r2         <= 8'h00;
            r3         <= 8'h00;
        end else begin
            // Glitch filtering
            scl_hist <= {scl_hist[3:0], scl};
            sda_hist <= {sda_hist[3:0], sda_i};
            if (scl_hist == 5'h1F)      scl_f <= 1'b1;
            else if (scl_hist == 5'h00) scl_f <= 1'b0;
            if (sda_hist == 5'h1F)      sda_f <= 1'b1;
            else if (sda_hist == 5'h00) sda_f <= 1'b0;
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (stop_ev) begin
                state <= ST_IDLE;
                sda_o <= 1'b1;
            end else if (start_ev) begin
                state       <= ST_RX;
                cur_is_addr <= 1'b1;
                bitcnt      <= 3'd0;
                shreg       <= 8'h00;
                sda_o       <= 1'b1;
            end else begin
                case (state)
                    ST_IDLE: begin
                        // ignore bus until START
                    end

                    ST_RX: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (bitcnt == 3'd7) begin
                                byte_buf <= {shreg[6:0], sda_f};
                                bitcnt   <= 3'd0;
                                state    <= ST_RX_ACKD;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    ST_RX_ACKD: begin
                        if (scl_fall) begin
                            if (cur_is_addr && !addr_match) begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end else begin
                                sda_o <= 1'b0;
                                state <= ST_RX_ACK;
                            end
                        end
                    end

                    ST_RX_ACK: begin
                        if (scl_fall) begin
                            if (cur_is_addr) begin
                                cur_is_addr <= 1'b0;
                                if (rw_bit) begin
                                    state   <= ST_TX;
                                    bitcnt  <= 3'd0;
                                    tx_byte <= rd_val(ptr);
                                    sda_o   <= rd_val(ptr) >> 7;
                                end else begin
                                    state <= ST_RX;
                                    first <= 1'b1;
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                // data byte from master has been acknowledged
                                state <= ST_RX;
                                sda_o <= 1'b1;
                                first <= 1'b0;
                                if (first) begin
                                    ptr <= byte_buf;
                                end else begin
                                    ptr <= ptr_p1;
                                    case (ptr)
                                        8'd0: r0 <= byte_buf;
                                        8'd1: r1 <= byte_buf;
                                        8'd2: r2 <= byte_buf;
                                        8'd3: r3 <= byte_buf;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end

                    ST_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o  <= 1'b1;
                                state  <= ST_TX_ACK;
                                bitcnt <= 3'd0;
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                                sda_o  <= tx_byte[6 - bitcnt];
                            end
                        end
                    end

                    ST_TX_ACK: begin
                        if (scl_rise) begin
                            m_ack <= ~sda_f;
                        end else if (scl_fall) begin
                            ptr <= ptr_p1;
                            if (m_ack) begin
                                state   <= ST_TX;
                                bitcnt  <= 3'd0;
                                tx_byte <= rd_val(ptr_p1);
                                sda_o   <= rd_val(ptr_p1) >> 7;
                            end else begin
                                state <= ST_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                    end

                    default: begin
                        state <= ST_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
