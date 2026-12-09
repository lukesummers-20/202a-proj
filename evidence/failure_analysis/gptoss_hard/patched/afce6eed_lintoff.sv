/* verilator lint_off BLKANDNBLK */
module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
    //===================================================================
    // Register file
    //===================================================================
    // PRER – prescale register (16‑bit, reset 0xFFFF)
    logic [7:0] prer_low;      // address 0
    logic [7:0] prer_high;     // address 1

    // CTR – control register (reset 0x00)
    //  bit7 EN, bit6 IEN, others RO/0
    logic [7:0] ctr;           // address 2

    // TXR – transmit register (write only)
    logic [7:0] txr;           // address 3 (write)

    // RXR – receive register (read only)
    logic [7:0] rxr;           // address 3 (read)

    // CR – command register (write only)
    // 7 STA, 6 STO, 5 RD, 4 WR, 3 ACK, 0 IACK
    logic [7:0] cr;            // address 4 (write)

    // SR – status register (read only)
    // 7 RxACK, 6 BUSY, 5 AL, 1 TIP, 0 IF (others 0)
    logic [7:0] sr;            // address 4 (read)

    //===================================================================
    // Internal control/status
    //===================================================================
    typedef enum logic [3:0] {
        IDLE,
        START,
        TX_BYTE,
        TX_ACK,
        RX_BYTE,
        RX_ACK,
        STOP,
        DONE
    } i2c_state_t;

    i2c_state_t   state, next_state;
    logic [3:0]   bit_cnt;           // 0‑7 for data bits
    logic [7:0]   tx_shift;         // shift register for TX
    logic [7:0]   rx_shift;         // shift register for RX
    logic         tip;              // transaction in progress
    logic         busy;             // bus busy
    logic         al;               // arbitration lost
    logic         iflag;            // interrupt flag (IF)
    logic [7:0]   cmd_reg;          // latched command register
    logic         iack_set;         // IACK seen

    //===================================================================
    // Clock divider – generates SCL phases respecting PRER and stretch
    //===================================================================
    logic [15:0]  p_val;            // PRER + 1
    logic [15:0]  scl_cnt;
    logic         scl_phase;       // 0 = low phase, 1 = high phase
    logic         scl_phase_next;
    logic         scl_rising, scl_falling;
    logic         prev_scl_phase;

    assign p_val = {prer_high, prer_low} + 16'd1;

    // Phase counter (only active while a transfer is in progress)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_cnt       <= 16'd0;
            scl_phase     <= 1'b0;
            prev_scl_phase<= 1'b0;
        end else if (tip) begin
            prev_scl_phase <= scl_phase;
            // low phase – we always pull the line low
            if (scl_phase == 1'b0) begin
                if (scl_cnt == p_val-1) begin
                    scl_cnt   <= 16'd0;
                    scl_phase <= 1'b1;                // go to high phase
                end else begin
                    scl_cnt   <= scl_cnt + 1'b1;
                end
            end else begin
                // high phase – we release the line, but must wait for slave release
                if (scl_i) begin                     // line really high (no stretch)
                    if (scl_cnt == p_val-1) begin
                        scl_cnt   <= 16'd0;
                        scl_phase <= 1'b0;            // next low phase
                    end else begin
                        scl_cnt   <= scl_cnt + 1'b1;
                    end
                end else begin
                    // slave is stretching – hold counting, keep line released
                    scl_cnt   <= 16'd0;
                end
            end
        end else begin
            // No transaction – keep lines released
            scl_cnt       <= 16'd0;
            scl_phase     <= 1'b0;
            prev_scl_phase<= 1'b0;
        end
    end

    assign scl_rising  = (prev_scl_phase == 1'b0) && (scl_phase == 1'b1);
    assign scl_falling = (prev_scl_phase == 1'b1) && (scl_phase == 1'b0);

    // Drive SCL output (open‑drain)
    assign scl_o = (scl_phase == 1'b0) ? 1'b0 : 1'b1;   // low phase = pull, high phase = release

    //===================================================================
    // Bus register interface – single‑cycle acknowledge
    //===================================================================
    logic ack_reg;
    assign ack_o = ack_reg;

    // Read‑data multiplexer (combinational)
    logic [7:0] read_data;
    always_comb begin
        case (adr_i)
            3'd0:   read_data = prer_low;
            3'd1:   read_data = prer_high;
            3'd2:   read_data = ctr;
            3'd3:   read_data = rxr;          // RXR
            3'd4:   read_data = sr;
            default: read_data = 8'h00;
        endcase
    end

    // Generate dat_o only for reads
    always_ff @(posedge clk) begin
        if (rst) begin
            dat_o <= 8'h00;
        end else if (cyc_i && stb_i && !we_i) begin
            dat_o <= read_data;
        end
    end

    // Register write handling
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_low     <= 8'hFF;
            prer_high    <= 8'hFF;
            ctr          <= 8'h00;
            txr          <= 8'h00;
            cr           <= 8'h00;
            // status bits
            tip          <= 1'b0;
            busy         <= 1'b0;
            al           <= 1'b0;
            iflag        <= 1'b0;
            sr           <= 8'h00;
            cmd_reg      <= 8'h00;
            iack_set     <= 1'b0;
            ack_reg      <= 1'b0;
        end else begin
            // ----- acknowledge generation -----
            if (cyc_i && stb_i && !ack_reg) begin
                ack_reg <= 1'b1;                 // one‑cycle ack
                if (we_i) begin                  // write operation
                    case (adr_i)
                        3'd0: prer_low  <= dat_i;
                        3'd1: prer_high <= dat_i;
                        3'd2: ctr       <= dat_i;
                        3'd3: txr       <= dat_i;
                        3'd4: begin
                                cr   <= dat_i;
                                // IACK handling – clear IF flag
                                if (dat_i[0]) begin
                                    iflag    <= 1'b0;
                                    iack_set <= 1'b1;
                                end else begin
                                    iack_set <= 1'b0;
                                end
                                // Command start – only if EN=1 and a command bit is set
                                if (ctr[7] && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                                    cmd_reg <= dat_i;   // latch command
                                    tip     <= 1'b1;    // transaction now in progress
                                    busy    <= 1'b1;
                                    al      <= 1'b0;    // clear arbitration‑lost flag on new start
                                end
                              end
                        default: ; // unused addresses
                    endcase
                end
            end else begin
                ack_reg <= 1'b0;
            end
        end
    end

    //===================================================================
    // I2C transaction state machine
    //===================================================================
    // Helper: extract command bits
    logic cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    assign cmd_sta = cmd_reg[7];
    assign cmd_sto = cmd_reg[6];
    assign cmd_rd  = cmd_reg[5];
    assign cmd_wr  = cmd_reg[4];
    assign cmd_ack = cmd_reg[3];

    // Update status register fields (SR)
    always_comb begin
        sr = 8'h00;
        sr[7] = (cmd_wr) ? 1'b0 : 1'b0;           // placeholder – RxACK filled later
        sr[6] = busy;
        sr[5] = al;
        sr[1] = tip;
        sr[0] = iflag;
    end

    // Interrupt output (may be delayed up to two cycles – modelled with a pipeline)
    logic [1:0] inta_pipe;
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_pipe <= 2'b00;
        end else begin
            inta_pipe[0] <= (iflag && ctr[6]);   // IF && IEN
            inta_pipe[1] <= inta_pipe[0];
        end
    end
    assign inta_o = inta_pipe[1];

    // Arbitration‑lost detection (must happen while we are trying to drive a '1')
    logic arb_lost;
    always_comb begin
        // We are releasing SDA (driving high) and see SDA low while SCL high
        arb_lost = (scl_i && sda_i == 1'b0 && sda_o == 1'b1 && (state != IDLE));
    end

    // State transition logic
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            bit_cnt  <= 4'd0;
            tx_shift <= 8'h00;
            rx_shift <= 8'h00;
            sda_o    <= 1'b1;                     // release data line
        end else if (arb_lost) begin
            // Arbitration lost – abort transaction
            al      <= 1'b1;
            iflag   <= 1'b1;
            tip     <= 1'b0;
            busy    <= 1'b0;
            state   <= IDLE;
            sda_o   <= 1'b1;                     // release line
            // the master releases the lines within 4 cycles – modelled by immediate release
        end else begin
            state <= next_state;

            // default data line release – overridden in specific states
            if (state == IDLE) sda_o <= 1'b1;

            case (state)
                IDLE: begin
                    if (tip) begin
                        // a command was latched – start processing
                        if (cmd_sta) begin
                            next_state <= START;
                        end else if (cmd_wr) begin
                            next_state <= TX_BYTE;
                        end else if (cmd_rd) begin
                            next_state <= RX_BYTE;
                        end else if (cmd_sto) begin
                            next_state <= STOP;
                        end else begin
                            next_state <= DONE; // nothing to do
                        end
                        // prepare shift registers
                        tx_shift <= txr;
                        rx_shift <= 8'h00;
                        bit_cnt  <= 4'd0;
                    end else begin
                        next_state <= IDLE;
                    end
                end

                // -----------------------------------------------------------
                // START condition
                // -----------------------------------------------------------
                START: begin
                    // Wait for both lines released and high
                    if (scl_i && sda_i) begin
                        // generate start: pull SDA low while SCL stays high
                        sda_o <= 1'b0;
                        // after at least one clock period we move on
                        next_state <= (cmd_wr) ? TX_BYTE :
                                      (cmd_rd) ? RX_BYTE :
                                      (cmd_sto) ? STOP : DONE;
                    end else begin
                        next_state <= START;
                    end
                end

                // -----------------------------------------------------------
                // TRANSMIT BYTE (WR)
                // -----------------------------------------------------------
                TX_BYTE: begin
                    // drive data bit on SCL low phase
                    if (scl_phase == 1'b0) begin
                        sda_o <= tx_shift[7 - bit_cnt];
                    end else begin
                        sda_o <= 1'b1; // release during high
                    end

                    // advance bit counter on falling edge (after a full high‑low cycle)
                    if (scl_falling) begin
                        if (bit_cnt == 4'd7) begin
                            next_state <= TX_ACK;
                            bit_cnt   <= 4'd0;
                        end else begin
                            bit_cnt   <= bit_cnt + 1'b1;
                            next_state <= TX_BYTE;
                        end
                    end else begin
                        next_state <= TX_BYTE;
                    end
                end

                // -----------------------------------------------------------
                // ACK after transmitted byte
                // -----------------------------------------------------------
                TX_ACK: begin
                    // Release SDA (master sends a ‘1’) during the 9th clock low phase
                    if (scl_phase == 1'b0) begin
                        sda_o <= 1'b1; // release
                    end

                    // Sample ACK from slave on the 9th high phase
                    if (scl_rising) begin
                        // slave drives ACK low for ACK, high for NACK
                        sr[7] <= sda_i; // store RxACK (0 = ACK, 1 = NACK)
                        if (cmd_sto) begin
                            next_state <= STOP;
                        end else begin
                            // hold bus low (SCL stays low) waiting for next command
                            next_state <= DONE;
                        end
                    end else begin
                        next_state <= TX_ACK;
                    end
                end

                // -----------------------------------------------------------
                // RECEIVE BYTE (RD)
                // -----------------------------------------------------------
                RX_BYTE: begin
                    // Release SDA during data bits – slave drives the line
                    if (scl_phase == 1'b0) begin
                        sda_o <= 1'b1; // ensure released
                    end

                    // Sample data on SCL high phase
                    if (scl_rising) begin
                        rx_shift[7 - bit_cnt] <= sda_i;
                    end

                    // Advance bit counter on falling edge
                    if (scl_falling) begin
                        if (bit_cnt == 4'd7) begin
                            next_state <= RX_ACK;
                            bit_cnt   <= 4'd0;
                        end else begin
                            bit_cnt   <= bit_cnt + 1'b1;
                            next_state <= RX_BYTE;
                        end
                    end else begin
                        next_state <= RX_BYTE;
                    end
                end

                // -----------------------------------------------------------
                // ACK after received byte
                // -----------------------------------------------------------
                RX_ACK: begin
                    // Master drives ACK/NACK during the 9th clock low phase
                    if (scl_phase == 1'b0) begin
                        // cmd_ack == 0  -> ACK (pull low)
                        // cmd_ack == 1  -> NACK (release)
                        sda_o <= cmd_ack ? 1'b1 : 1'b0;
                    end else begin
                        sda_o <= 1'b1; // release during high
                    end

                    // After the ninth high phase, store received byte
                    if (scl_rising) begin
                        rxr <= rx_shift;
                        if (cmd_sto) begin
                            next_state <= STOP;
                        end else begin
                            next_state <= DONE;
                        end
                    end else begin
                        next_state <= RX_ACK;
                    end
                end

                // -----------------------------------------------------------
                // STOP condition
                // -----------------------------------------------------------
                STOP: begin
                    // Ensure data line low for at least P cycles before clock rises
                    if (scl_phase == 1'b0) begin
                        sda_o <= 1'b0; // pull low
                    end else begin
                        // Generate stop: release SDA while SCL stays high
                        sda_o <= 1'b1; // release data (rising edge)
                        // After stop, transaction ends
                        next_state <= DONE;
                    end
                end

                // -----------------------------------------------------------
                // DONE – transaction finished, cleanup
                // -----------------------------------------------------------
                DONE: begin
                    tip  <= 1'b0;
                    // IF flag set at end of any command (including arbitration lost)
                    iflag <= 1'b1;
                    next_state <= IDLE;
                end

                default: begin
                    next_state <= IDLE;
                end
            endcase
        end
    end

endmodule
