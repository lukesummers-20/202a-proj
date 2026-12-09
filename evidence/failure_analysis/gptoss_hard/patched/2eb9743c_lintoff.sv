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
    // ------------------------------------------------------------
    // Register file
    // ------------------------------------------------------------
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register
    // ------------------------------------------------------------
    // Status bits
    // ------------------------------------------------------------
    logic        rxack;   // SR[7]
    logic        busy;    // SR[6]
    logic        al;      // SR[5]
    logic        tip;    // SR[1]
    logic        iflag;   // SR[0]
    // ------------------------------------------------------------
    // Command latch
    // ------------------------------------------------------------
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        command_pending;   // a command awaiting execution
    // ------------------------------------------------------------
    // Bus interface handling (ack_o generation)
    // ------------------------------------------------------------
    logic access_active;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o          <= 1'b0;
            access_active  <= 1'b0;
        end else begin
            if (cyc_i && stb_i && !access_active) begin
                ack_o         <= 1'b1;      // single-cycle acknowledge
                access_active <= 1'b1;
            end else begin
                ack_o         <= 1'b0;
                if (!cyc_i || !stb_i)
                    access_active <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Register read/write handling
    // ------------------------------------------------------------
    // Write side
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= 16'hFFFF;
            ctr           <= 8'h00;
            txr           <= 8'h00;
            // command latch cleared
            cmd_sta       <= 1'b0;
            cmd_sto       <= 1'b0;
            cmd_rd        <= 1'b0;
            cmd_wr        <= 1'b0;
            cmd_ack       <= 1'b0;
            command_pending <= 1'b0;
            iflag         <= 1'b0; // cleared on reset
        end else begin
            if (ack_o && we_i) begin
                unique case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr          <= dat_i;
                    3'd3: txr          <= dat_i;
                    3'd4: begin
                        // capture command register
                        cmd_sta <= dat_i[7];
                        cmd_sto <= dat_i[6];
                        cmd_rd  <= dat_i[5];
                        cmd_wr  <= dat_i[4];
                        cmd_ack <= dat_i[3];
                        // IACK clears IF
                        if (dat_i[0]) iflag <= 1'b0;
                        // command is valid only when EN is set and at least one command bit is active
                        if (ctr[7] && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4]))
                            command_pending <= 1'b1;
                        else
                            command_pending <= 1'b0;
                    end
                    default: ; // no action for unused addresses
                endcase
            end
        end
    end

    // Read side
    always_comb begin
        unique case (adr_i)
            3'd0: dat_o = prer[7:0];
            3'd1: dat_o = prer[15:8];
            3'd2: dat_o = ctr;
            3'd3: dat_o = rxr;
            3'd4: dat_o = {rxack, busy, al, 3'b0, tip, iflag};
            default: dat_o = 8'h00;
        endcase
    end

    // ------------------------------------------------------------
    // Simple clock divider (P = PRER + 1)
    // ------------------------------------------------------------
    logic [15:0] prescale;    // PRER + 1
    logic [15:0] clk_cnt;
    logic        scl_phase;   // 0 = low, 1 = high

    assign prescale = prer + 1'b1;

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt   <= 16'd0;
            scl_phase <= 1'b1; // idle high
        end else begin
            if (clk_cnt == 16'd0) begin
                scl_phase <= ~scl_phase;
                clk_cnt   <= prescale - 1'b1;
            end else begin
                clk_cnt <= clk_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // I2C state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_DATA,
        S_STOP,
        S_DONE
    } state_t;

    state_t state, next_state;
    logic [3:0] bit_cnt;          // 0..9 (9 = ack bit)
    logic       sda_o_drv;        // internal driver before assignment
    logic       scl_o_drv;       // internal driver before assignment

    // Default driver values
    always_comb begin
        sda_o_drv = 1'b1; // released
        scl_o_drv = 1'b1; // released
    end

    // State transitions
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            tip            <= 1'b0;
            iflag          <= 1'b0;
            rxack          <= 1'b0;
            busy           <= 1'b0;
            al             <= 1'b0;
            bit_cnt        <= 4'd0;
            sda_o          <= 1'b1;
            scl_o          <= 1'b1;
        end else begin
            state <= next_state;

            // Drive scl_o (open drain)
            scl_o <= scl_o_drv;

            // Drive sda_o (open drain)
            sda_o <= sda_o_drv;

            // Capture Rx bit during read
            if (state == S_DATA && scl_phase && bit_cnt < 4'd8 && cmd_rd && scl_phase) begin
                rxr[7-bit_cnt] <= sda_i;
            end

            // Capture RxACK after a write
            if (state == S_DATA && scl_phase && bit_cnt == 4'd9 && cmd_wr) begin
                rxack <= sda_i; // 0 = ACK, 1 = NACK
            end
        end
    end

    // Next‑state logic and output driver control
    always_comb begin
        // default assignments
        next_state = state;
        sda_o_drv = 1'b1;
        scl_o_drv = 1'b1;

        // SCL output: drive low during low phase, release during high phase (unless overridden)
        scl_o_drv = scl_phase ? 1'b1 : 1'b0;

        case (state)
            S_IDLE: begin
                // wait for a new command
                if (command_pending) begin
                    // TIP is asserted for read/write commands
                    tip = (cmd_wr || cmd_rd);
                    // BUSY becomes true on a START, otherwise stays as is
                    if (cmd_sta) begin
                        next_state = S_START;
                    end else if (cmd_wr || cmd_rd) begin
                        next_state = S_DATA;
                        bit_cnt   = 4'd0;
                    end else if (cmd_sto) begin
                        next_state = S_STOP;
                    end else begin
                        next_state = S_DONE;
                    end
                end
            end

            // --------------------------------------------------------
            // START condition: SDA falls while SCL is high
            // --------------------------------------------------------
            S_START: begin
                // ensure we are in high phase before pulling SDA low
                if (scl_phase) begin
                    sda_o_drv = 1'b0; // pull SDA low → START
                end
                // after the falling edge, when we see a low phase we release SDA
                if (!scl_phase) begin
                    sda_o_drv = 1'b1; // release SDA
                    busy      = 1'b1; // BUSY flag set on START
                    // continue to next step
                    if (cmd_wr || cmd_rd) begin
                        next_state = S_DATA;
                        bit_cnt    = 4'd0;
                    end else if (cmd_sto) begin
                        next_state = S_STOP;
                    end else begin
                        next_state = S_DONE;
                    end
                end
            end

            // --------------------------------------------------------
            // DATA phase: transmit or receive 8 bits + ACK/NACK
            // --------------------------------------------------------
            S_DATA: begin
                // Drive SDA during low phase for write, release for read
                if (!scl_phase) begin
                    if (cmd_wr) begin
                        sda_o_drv = txr[7-bit_cnt];
                    end else begin
                        sda_o_drv = 1'b1; // release line for read
                    end
                end else begin
                    // High phase: sample data (read) or handle ACK/NACK
                    if (bit_cnt == 4'd9) begin
                        // ninth clock pulse (ACK/NACK)
                        if (cmd_wr) begin
                            // master releases line, ACK bit captured by RxACK (already captured above)
                            sda_o_drv = 1'b1;
                        end else if (cmd_rd) begin
                            // master drives ACK/NACK according to cmd_ack
                            sda_o_drv = cmd_ack ? 1'b1 : 1'b0;
                        end
                    end
                end

                // Increment bit counter at each high phase transition
                if (scl_phase && (bit_cnt < 4'd9)) begin
                    bit_cnt = bit_cnt + 1'b1;
                end

                // End of byte handling
                if (bit_cnt == 4'd9 && scl_phase) begin
                    // All bits (including ACK/NACK) done
                    if (cmd_sto) begin
                        next_state = S_STOP;
                    end else begin
                        next_state = S_DONE;
                    end
                end
            end

            // --------------------------------------------------------
            // STOP condition: SDA rises while SCL is high
            // --------------------------------------------------------
            S_STOP: begin
                // Ensure SDA is low while SCL is low
                if (!scl_phase) begin
                    sda_o_drv = 1'b0; // pull SDA low
                end else begin
                    // SCL is high → release SDA to generate STOP
                    sda_o_drv = 1'b1; // release SDA (rising edge)
                    busy      = 1'b0; // BUSY clears on STOP
                    next_state = S_DONE;
                end
            end

            // --------------------------------------------------------
            // DONE: command finished, set status flags
            // --------------------------------------------------------
            S_DONE: begin
                tip   = 1'b0;
                iflag = 1'b1; // set interrupt flag
                // Clear command latch
                command_pending = 1'b0;
                // Return to idle
                next_state = S_IDLE;
            end

            default: begin
                next_state = S_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------
    // Interrupt output
    // ------------------------------------------------------------
    assign inta_o = iflag && ctr[6];

endmodule
