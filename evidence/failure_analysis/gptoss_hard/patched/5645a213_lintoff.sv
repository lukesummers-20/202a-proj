/* verilator lint_off BLKANDNBLK */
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
    //==========================================================
    // 1. Glitch‑filtered SCL and SDA
    //==========================================================
    // ---- SCL filter ------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic scl_filt;                 // filtered version
    logic [2:0] scl_cnt;           // counts unstable cycles
    logic scl_last;                // last stable value

    // ---- SDA filter ------------------------------------------------
    logic sda_sync0, sda_sync1;
    logic sda_filt;                // filtered version
    logic [2:0] sda_cnt;
    logic sda_last;

    //--- filtering logic (ignore pulses <=4 clk cycles) -----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync0   <= 1'b1;
            scl_sync1   <= 1'b1;
            scl_last    <= 1'b1;
            scl_cnt     <= 3'd0;
            scl_filt    <= 1'b1;

            sda_sync0   <= 1'b1;
            sda_sync1   <= 1'b1;
            sda_last    <= 1'b1;
            sda_cnt     <= 3'd0;
            sda_filt    <= 1'b1;
        end else begin
            // ---- SCL ----
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            if (scl_sync1 != scl_last) begin
                if (scl_cnt == 3'd4) begin
                    scl_last <= scl_sync1;
                    scl_cnt  <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            scl_filt <= scl_last;

            // ---- SDA ----
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;
            if (sda_sync1 != sda_last) begin
                if (sda_cnt == 3'd4) begin
                    sda_last <= sda_sync1;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
            sda_filt <= sda_last;
        end
    end

    //==========================================================
    // 2. Edge detection (on filtered signals)
    //==========================================================
    logic scl_f_r, scl_f_l;          // rising / falling edges
    logic sda_f_r, sda_f_l;
    logic scl_filt_d, sda_filt_d;    // one‑cycle delayed versions

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    assign scl_f_r =  scl_filt && !scl_filt_d;  // low -> high
    assign scl_f_l = !scl_filt &&  scl_filt_d; // high -> low
    assign sda_f_r =  sda_filt && !sda_filt_d;
    assign sda_f_l = !sda_filt &&  sda_filt_d;

    //==========================================================
    // 3. START / STOP detection
    //==========================================================
    logic start_cond, stop_cond;

    // START: falling edge of SDA while SCL high
    assign start_cond = sda_filt_d && !sda_filt && scl_filt;
    // STOP : rising edge of SDA while SCL high
    assign stop_cond  = !sda_filt_d && sda_filt && scl_filt;

    //==========================================================
    // 4. Internal registers
    //==========================================================
    // Register file (RW)
    logic [7:0] reg0_q, reg1_q, reg2_q, reg3_q;

    // Output assignments
    assign reg0_o = reg0_q;
    assign reg1_o = reg1_q;
    assign reg2_o = reg2_q;
    assign reg3_o = reg3_q;

    // Pointer (address in register map)
    logic [7:0] ptr_reg;

    // Shift registers for RX/TX
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;

    // Bit counter (0‑7 for data bits)
    logic [2:0] bit_cnt;

    // Flags
    logic       dir_write;          // 0 = write (master -> slave), 1 = read (slave -> master)
    logic       addr_match;         // address equals 0x3C ?
    logic [7:0] temp_data;          // data byte just received (write)

    //================================================================
    // 5. State machine definition (using enum)
    //================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_RECV_ADDR,
        S_ACK_ADDR_ASSERT,
        S_ACK_ADDR_RELEASE,
        S_RECV_PTR,
        S_ACK_PTR_ASSERT,
        S_ACK_PTR_RELEASE,
        S_RECV_DATA,
        S_ACK_DATA_ASSERT,
        S_ACK_DATA_RELEASE,
        S_TX_BYTE,
        S_WAIT_MASTER_ACK,
        S_IGNORE
    } state_t;

    state_t cur_state, nxt_state;

    //================================================================
    // 6. Helper function: read register map
    //================================================================
    function automatic logic [7:0] read_reg_map (input logic [7:0] addr);
        case (addr)
            8'h00:   return reg0_q;
            8'h01:   return reg1_q;
            8'h02:   return reg2_q;
            8'h03:   return reg3_q;
            8'h04:   return reg4_i;
            8'h05:   return reg5_i;
            8'h06:   return reg6_i;
            8'h07:   return reg7_i;
            default: return 8'h00;
        endcase
    endfunction

    //================================================================
    // 7. Sequential logic – state register & main FSM
    //================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state     <= S_IDLE;
            sda_o         <= 1'b1;
            ptr_reg       <= 8'h00;
            reg0_q        <= 8'h00;
            reg1_q        <= 8'h00;
            reg2_q        <= 8'h00;
            reg3_q        <= 8'h00;
            rx_shift      <= 8'h00;
            tx_shift      <= 8'h00;
            bit_cnt       <= 3'd0;
            dir_write     <= 1'b0;
            addr_match    <= 1'b0;
            temp_data     <= 8'h00;
        end else begin
            // -----------------------------------------------------------------
            // Asynchronous control: START / STOP have priority over FSM steps
            // -----------------------------------------------------------------
            if (start_cond) begin
                // start a new transfer – next byte will be address
                cur_state   <= S_RECV_ADDR;
                bit_cnt     <= 3'd0;
                rx_shift    <= 8'h00;
                sda_o       <= 1'b1;        // release line before ACK
            end else if (stop_cond) begin
                // any ongoing transfer ends
                cur_state   <= S_IDLE;
                sda_o       <= 1'b1;
            end else begin
                // Normal FSM progression
                cur_state <= nxt_state;

                // -----------------------------------------------------------------
                // Actions that belong to particular states (combinational below)
                // -----------------------------------------------------------------
                case (cur_state)
                    // -------------------------------------------------------------
                    // Receive address byte (8 bits)
                    // -------------------------------------------------------------
                    S_RECV_ADDR: begin
                        if (scl_f_r) begin
                            rx_shift <= {rx_shift[6:0], sda_filt};
                            bit_cnt  <= bit_cnt + 3'd1;
                        end
                    end

                    // -------------------------------------------------------------
                    // ACK for address byte
                    // -------------------------------------------------------------
                    S_ACK_ADDR_ASSERT: begin
                        if (scl_f_l) begin
                            // drive ACK (low) only if address matches
                            sda_o <= addr_match ? 1'b0 : 1'b1;
                        end
                    end
                    S_ACK_ADDR_RELEASE: begin
                        if (scl_f_l) begin
                            sda_o <= 1'b1; // release line after ACK low period
                        end
                    end

                    // -------------------------------------------------------------
                    // Receive register pointer (write transfers)
                    // -------------------------------------------------------------
                    S_RECV_PTR: begin
                        if (scl_f_r) begin
                            rx_shift <= {rx_shift[6:0], sda_filt};
                            bit_cnt  <= bit_cnt + 3'd1;
                        end
                    end
                    S_ACK_PTR_ASSERT: begin
                        if (scl_f_l) begin
                            sda_o <= 1'b0; // always ACK pointer
                        end
                    end
                    S_ACK_PTR_RELEASE: begin
                        if (scl_f_l) begin
                            sda_o <= 1'b1;
                        end
                    end

                    // -------------------------------------------------------------
                    // Receive data byte (write transfers after pointer)
                    // -------------------------------------------------------------
                    S_RECV_DATA: begin
                        if (scl_f_r) begin
                            rx_shift <= {rx_shift[6:0], sda_filt};
                            bit_cnt  <= bit_cnt + 3'd1;
                        end
                    end
                    S_ACK_DATA_ASSERT: begin
                        if (scl_f_l) begin
                            sda_o <= 1'b0; // ACK data
                        end
                    end
                    S_ACK_DATA_RELEASE: begin
                        if (scl_f_l) begin
                            sda_o <= 1'b1;
                            // write to registers 0‑3 if applicable
                            case (ptr_reg)
                                8'h00: reg0_q <= rx_shift;
                                8'h01: reg1_q <= rx_shift;
                                8'h02: reg2_q <= rx_shift;
                                8'h03: reg3_q <= rx_shift;
                                default: ; // read‑only or undefined – ignore
                            endcase
                            // increment pointer (wrap automatically)
                            ptr_reg <= ptr_reg + 8'd1;
                        end
                    end

                    // -------------------------------------------------------------
                    // Transmit byte (read transfers)
                    // -------------------------------------------------------------
                    S_TX_BYTE: begin
                        // drive bit on falling edge of SCL
                        if (scl_f_l) begin
                            if (bit_cnt < 3'd8) begin
                                sda_o <= tx_shift[7];
                            end else begin
                                sda_o <= 1'b1; // release during ACK bit time
                            end
                        end
                        // shift and count on rising edge
                        if (scl_f_r) begin
                            if (bit_cnt < 3'd8) begin
                                tx_shift <= {tx_shift[6:0], 1'b0};
                                bit_cnt  <= bit_cnt + 3'd1;
                            end else begin
                                // finished sending 8 bits, move to master‑ACK state
                                bit_cnt <= 3'd0;
                                // transition handled in combinational nxt_state
                            end
                        end
                    end

                    // -------------------------------------------------------------
                    // Wait for master ACK after a transmitted byte
                    // -------------------------------------------------------------
                    S_WAIT_MASTER_ACK: begin
                        if (scl_f_r) begin
                            // master ACK sampled high‑level (1 = NACK, 0 = ACK)
                            if (sda_filt == 1'b0) begin
                                // Master ACK – advance pointer and send next byte
                                ptr_reg <= ptr_reg + 8'd1;
                                tx_shift <= read_reg_map(ptr_reg + 8'd1);
                            end else begin
                                // NACK – go idle; further bytes ignored until next START
                                sda_o <= 1'b1;
                            end
                        end
                    end

                    // -------------------------------------------------------------
                    // Ignore any bytes after a non‑matching address
                    // -------------------------------------------------------------
                    S_IGNORE: begin
                        // stay in this state until next START/STOP (handled above)
                    end

                    default: begin
                        // no additional actions
                    end
                endcase
            end
        end
    end

    //================================================================
    // 8. Combinational next‑state logic
    //================================================================
    always_comb begin
        // default stay in current state
        nxt_state = cur_state;

        case (cur_state)
            S_IDLE: begin
                // nothing – waiting for START (handled in sequential block)
            end

            S_RECV_ADDR: begin
                if (bit_cnt == 3'd8) begin
                    // address byte complete
                    addr_match = (rx_shift[7:1] == 7'h3C);
                    dir_write  = rx_shift[0]; // 0 = write, 1 = read
                    nxt_state  = S_ACK_ADDR_ASSERT;
                end
            end

            S_ACK_ADDR_ASSERT: begin
                // wait for falling edge (ack driven) then go to release
                if (scl_f_l) begin
                    nxt_state = S_ACK_ADDR_RELEASE;
                end
            end
            S_ACK_ADDR_RELEASE: begin
                // after releasing, decide next state based on address & direction
                if (!addr_match) begin
                    nxt_state = S_IGNORE; // unknown device – ignore rest
                end else if (!dir_write) begin
                    // write transfer – next byte is pointer
                    nxt_state = S_RECV_PTR;
                    bit_cnt  = 3'd0;
                    rx_shift = 8'h00;
                end else begin
                    // read transfer – prepare first output byte
                    tx_shift = read_reg_map(ptr_reg);
                    bit_cnt  = 3'd0;
                    nxt_state = S_TX_BYTE;
                end
            end

            // ----- Pointer byte handling (write) -----
            S_RECV_PTR: begin
                if (bit_cnt == 3'd8) begin
                    ptr_reg  = rx_shift; // store pointer
                    nxt_state = S_ACK_PTR_ASSERT;
                end
            end
            S_ACK_PTR_ASSERT: begin
                if (scl_f_l) begin
                    nxt_state = S_ACK_PTR_RELEASE;
                end
            end
            S_ACK_PTR_RELEASE: begin
                if (scl_f_l) begin
                    // after ACK, start receiving data bytes
                    nxt_state = S_RECV_DATA;
                    bit_cnt  = 3'd0;
                    rx_shift = 8'h00;
                end
            end

            // ----- Data byte handling (write) -----
            S_RECV_DATA: begin
                if (bit_cnt == 3'd8) begin
                    nxt_state = S_ACK_DATA_ASSERT;
                end
            end
            S_ACK_DATA_ASSERT: begin
                if (scl_f_l) begin
                    nxt_state = S_ACK_DATA_RELEASE;
                end
            end
            S_ACK_DATA_RELEASE: begin
                if (scl_f_l) begin
                    // stay in RECV_DATA to accept more bytes
                    nxt_state = S_RECV_DATA;
                    bit_cnt  = 3'd0;
                    rx_shift = 8'h00;
                end
            end

            // ----- Read (slave transmits) -----
            S_TX_BYTE: begin
                if (bit_cnt == 3'd8 && scl_f_r) begin
                    // finished transmitting 8 bits – next is master ACK
                    nxt_state = S_WAIT_MASTER_ACK;
                end
            end
            S_WAIT_MASTER_ACK: begin
                if (scl_f_r) begin
                    if (sda_filt == 1'b0) begin
                        // Master ACK → send next byte
                        tx_shift = read_reg_map(ptr_reg);
                        nxt_state = S_TX_BYTE;
                    end else begin
                        // Master NACK → idle
                        nxt_state = S_IDLE;
                    end
                end
            end

            // ----- Ignore state (non‑matching address) -----
            S_IGNORE: begin
                // stay here until START/STOP (handled upstream)
            end

            default: nxt_state = S_IDLE;
        endcase
    end

    //================================================================
    // 9. Output driving (sda_o) – handled in sequential block above
    //================================================================
    // (All assignments to sda_o are inside the state‑specific
    //  sequential logic above, ensuring changes only while SCL is low.)

endmodule
