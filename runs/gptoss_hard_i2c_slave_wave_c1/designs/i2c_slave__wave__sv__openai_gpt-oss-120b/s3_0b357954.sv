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
    // -------------------------------------------------
    // 1. Synchronise and glitch‑filter SCL and SDA
    // -------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

    logic scl_f, sda_f;                     // filtered, stable version
    logic [2:0] scl_cnt, sda_cnt;           // stability counters

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync0 <= 1'b1;
            scl_sync1 <= 1'b1;
            sda_sync0 <= 1'b1;
            sda_sync1 <= 1'b1;
            scl_f     <= 1'b1;
            sda_f     <= 1'b1;
            scl_cnt   <= 3'd0;
            sda_cnt   <= 3'd0;
        end else begin
            // 2‑stage synchroniser
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;

            // glitch filter: transition accepted only after ≥5 stable cycles
            if (scl_sync1 == scl_f) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) scl_f <= scl_sync1;
            end

            if (sda_sync1 == sda_f) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) sda_f <= sda_sync1;
            end
        end
    end

    // -------------------------------------------------
    // 2. Edge detection (on filtered signals)
    // -------------------------------------------------
    logic scl_f_d, sda_f_d; // previous filtered values

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f_d <= 1'b1;
            sda_f_d <= 1'b1;
        end else begin
            scl_f_d <= scl_f;
            sda_f_d <= sda_f;
        end
    end

    wire scl_rise  = (~scl_f_d) & scl_f;
    wire scl_fall  =  scl_f_d  & (~scl_f);
    wire start_cond = (scl_f == 1'b1) && (sda_f_d == 1'b1) && (sda_f == 1'b0);
    wire stop_cond  = (scl_f == 1'b1) && (sda_f_d == 1'b0) && (sda_f == 1'b1);

    // -------------------------------------------------
    // 3. Internal registers and state
    // -------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR_RECV,
        S_WRITE_RECV,
        S_ACK,
        S_WRITE_PROC,
        S_READ_PREP,
        S_READ_SEND,
        S_READ_ACK,
        S_IGNORE
    } state_t;

    state_t state, nxt_state;

    logic [7:0] rx_shift;      // received byte
    logic [2:0] bit_cnt;        // 0..7 for reception
    logic       byte_is_addr;   // 1 when the just‑received byte is the address
    logic       ack_seen_rise;  // helper for ACK timing
    logic       addr_match;    // address = 0x3C ?
    logic       dir_write;     // 1 = write direction, 0 = read
    logic       first_write;   // next received byte is the pointer
    logic [7:0] pointer;        // register pointer (0‑255)

    logic [7:0] tx_shift;       // byte to transmit during read
    logic [2:0] tx_bit_cnt;    // 0..7 while transmitting
    logic       master_ack;    // sampled ACK from master (0 = ACK)

    // internal read‑write registers
    logic [7:0] reg0, reg1, reg2, reg3;

    // -------------------------------------------------
    // 4. Sequential state update
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state           <= S_IDLE;
            sda_o           <= 1'b1;
            bit_cnt         <= 3'd0;
            rx_shift        <= 8'd0;
            byte_is_addr    <= 1'b0;
            ack_seen_rise   <= 1'b0;
            addr_match      <= 1'b0;
            dir_write       <= 1'b0;
            first_write     <= 1'b0;
            pointer         <= 8'd0;
            tx_shift        <= 8'd0;
            tx_bit_cnt      <= 3'd0;
            master_ack      <= 1'b1;
            reg0            <= 8'd0;
            reg1            <= 8'd0;
            reg2            <= 8'd0;
            reg3            <= 8'd0;
        end else begin
            // default actions
            sda_o       <= 1'b1;
            ack_seen_rise <= ack_seen_rise;

            // Global START handling (abort current transaction)
            if (start_cond) begin
                state        <= S_ADDR_RECV;
                bit_cnt      <= 3'd0;
                rx_shift     <= 8'd0;
                byte_is_addr <= 1'b1;
                ack_seen_rise<= 1'b0;
            end else if (stop_cond) begin
                state        <= S_IDLE;
                sda_o        <= 1'b1;
                // registers retain their values, pointer unchanged
            end else begin
                // state machine
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                        // stay idle until START
                    end

                    // -------------------------------------------------
                    // 5. Receive a byte (address or data)
                    // -------------------------------------------------
                    S_ADDR_RECV,
                    S_WRITE_RECV: begin
                        if (scl_rise) begin
                            rx_shift   <= {rx_shift[6:0], sda_f};
                            bit_cnt    <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // full byte received
                                state        <= S_ACK;
                                ack_seen_rise<= 1'b0;
                                // remember whether it was address
                                byte_is_addr <= (state == S_ADDR_RECV);
                            end
                        end
                    end

                    // -------------------------------------------------
                    // 6. Generate ACK (pull SDA low for the 9th pulse)
                    // -------------------------------------------------
                    S_ACK: begin
                        sda_o <= 1'b0; // pull low
                        if (scl_rise) ack_seen_rise <= 1'b1;
                        if (ack_seen_rise && scl_fall) begin
                            // ACK pulse finished
                            sda_o <= 1'b1; // release line
                            ack_seen_rise <= 1'b0;
                            // decide next state
                            if (byte_is_addr) begin
                                // decode address
                                if (rx_shift[7:1] == 7'h3C) begin
                                    addr_match <= 1'b1;
                                    dir_write  <= (rx_shift[0] == 1'b0);
                                    if (rx_shift[0] == 1'b0) begin // write
                                        first_write <= 1'b1; // next byte = pointer
                                        state       <= S_WRITE_RECV;
                                    end else begin // read
                                        state       <= S_READ_PREP;
                                    end
                                end else begin
                                    // not our address – ignore until next START/STOP
                                    addr_match <= 1'b0;
                                    state      <= S_IGNORE;
                                end
                            end else begin
                                // just received a data byte (pointer or register data)
                                state <= S_WRITE_PROC;
                            end
                            // reset bit counter for next byte
                            bit_cnt <= 3'd0;
                        end
                    end

                    // -------------------------------------------------
                    // 7. Process a received data byte (write transaction)
                    // -------------------------------------------------
                    S_WRITE_PROC: begin
                        if (first_write) begin
                            pointer     <= rx_shift;
                            first_write <= 1'b0;
                        end else begin
                            // write only to registers 0..3
                            unique case (pointer[2:0])
                                3'd0: reg0 <= rx_shift;
                                3'd1: reg1 <= rx_shift;
                                3'd2: reg2 <= rx_shift;
                                3'd3: reg3 <= rx_shift;
                                default: ; // ignore write to read‑only or out‑of‑range
                            endcase
                            pointer <= pointer + 8'd1; // wrap automatically
                        end
                        // prepare for next byte
                        state   <= S_WRITE_RECV;
                        bit_cnt <= 3'd0;
                    end

                    // -------------------------------------------------
                    // 8. Prepare a byte to transmit (read transaction)
                    // -------------------------------------------------
                    S_READ_PREP: begin
                        // select data according to pointer
                        unique case (pointer[2:0])
                            3'd0: tx_shift <= reg0;
                            3'd1: tx_shift <= reg1;
                            3'd2: tx_shift <= reg2;
                            3'd3: tx_shift <= reg3;
                            3'd4: tx_shift <= reg4_i;
                            3'd5: tx_shift <= reg5_i;
                            3'd6: tx_shift <= reg6_i;
                            3'd7: tx_shift <= reg7_i;
                            default: tx_shift <= 8'd0; // registers 8..255 return 0x00
                        endcase
                        tx_bit_cnt   <= 3'd0;
                        state        <= S_READ_SEND;
                    end

                    // -------------------------------------------------
                    // 9. Transmit bits (MSB first)
                    // -------------------------------------------------
                    S_READ_SEND: begin
                        if (scl_fall) begin
                            // drive next bit (or release after last)
                            if (tx_bit_cnt < 3'd8)
                                sda_o <= tx_shift[7 - tx_bit_cnt];
                            else
                                sda_o <= 1'b1; // release (should not happen)
                        end
                        if (scl_rise) begin
                            if (tx_bit_cnt < 3'd8) begin
                                tx_bit_cnt <= tx_bit_cnt + 3'd1;
                                if (tx_bit_cnt == 3'd7) begin
                                    // all 8 bits have been transmitted
                                    state <= S_READ_ACK;
                                    ack_seen_rise <= 1'b0;
                                end
                            end
                        end
                    end

                    // -------------------------------------------------
                    // 10. Sample master ACK after a read byte
                    // -------------------------------------------------
                    S_READ_ACK: begin
                        sda_o <= 1'b1; // release line for master ACK
                        if (scl_rise) begin
                            master_ack <= sda_f; // 0 = ACK, 1 = NACK
                            ack_seen_rise <= 1'b1;
                        end
                        if (ack_seen_rise && scl_fall) begin
                            // ACK pulse finished
                            ack_seen_rise <= 1'b0;
                            if (master_ack == 1'b0) begin
                                // master ACKed → continue with next byte
                                pointer <= pointer + 8'd1;
                                state   <= S_READ_PREP;
                            end else begin
                                // NACK → wait for STOP
                                state <= S_IDLE;
                            end
                        end
                    end

                    // -------------------------------------------------
                    // 11. Ignore everything until next START (address mismatch)
                    // -------------------------------------------------
                    S_IGNORE: begin
                        // stay here; a new START will move to S_ADDR_RECV
                    end

                    default: begin
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

    // -------------------------------------------------
    // 12. Drive outputs
    // -------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

endmodule
