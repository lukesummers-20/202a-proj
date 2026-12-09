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

    // --------------------------------------------------------------
    //  Register map
    // --------------------------------------------------------------
    //   0 : PRER low  byte   (write only, read returns low byte)
    //   1 : PRER high byte
    //   2 : CTR  (IEN|EN)
    //   3 : TXR (write) / RXR (read)
    //   4 : CR  (write) / SR  (read)
    // --------------------------------------------------------------

    //--- PRER -----------------------------------------------------------------
    logic [15:0] prer;            // prescale register, reset = 0xFFFF
    //--- CTR ------------------------------------------------------------------
    logic [7:0]  ctr;             // bit0 EN, bit1 IEN, bits7:2 reserved, reset = 0
    //--- TXR / RXR ------------------------------------------------------------
    logic [7:0]  txr, rxr;        // transmit / receive byte registers
    //--- CR / SR --------------------------------------------------------------
    logic [7:0]  cr;              // command register (write)
    //  SR bits definition
    localparam int SR_IF    = 7;
    localparam int SR_TIP   = 6;
    localparam int SR_AL    = 2;
    localparam int SR_BUSY  = 1;
    localparam int SR_RXACK = 0;

    logic [7:0]  sr;              // status register (read)

    //--- Bit positions ---------------------------------------------------------
    localparam int CTR_EN   = 0;
    localparam int CTR_IEN  = 1;

    localparam int CR_IACK  = 7;
    localparam int CR_ACK   = 4;
    localparam int CR_WR    = 3;
    localparam int CR_RD    = 2;
    localparam int CR_STO   = 1;
    localparam int CR_STA   = 0;

    // --------------------------------------------------------------
    //  Bus interface (simple Wishbone‑like)
    // --------------------------------------------------------------
    typedef enum logic [1:0] {
        BUS_IDLE,
        BUS_WAIT_ACK,
        BUS_ACKED
    } bus_state_t;

    bus_state_t   bus_state;
    logic         bus_req;          // high for one cycle when a transaction arrives
    logic [7:0]   bus_wdata;
    logic [2:0]   bus_adr;
    logic         bus_we;

    // -----------------------------------------------------------------
    //  Simple bus handshake – ack_o is high for exactly one clk cycle
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o      <= 1'b0;
            bus_state  <= BUS_IDLE;
            bus_req    <= 1'b0;
        end else begin
            case (bus_state)
                BUS_IDLE: begin
                    if (cyc_i && stb_i && !ack_o) begin
                        ack_o     <= 1'b1;
                        bus_state <= BUS_WAIT_ACK;
                        bus_req   <= 1'b1;
                        bus_we    <= we_i;
                        bus_adr   <= adr_i;
                        bus_wdata <= dat_i;
                    end else begin
                        ack_o     <= 1'b0;
                        bus_req   <= 1'b0;
                    end
                end
                BUS_WAIT_ACK: begin
                    // keep ack high for exactly one cycle
                    ack_o     <= 1'b0;
                    bus_state <= BUS_ACKED;
                end
                BUS_ACKED: begin
                    bus_state <= BUS_IDLE;
                end
                default: begin
                    bus_state <= BUS_IDLE;
                end
            endcase
        end
    end

    // -----------------------------------------------------------------
    //  Register read data multiplexer
    // -----------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (bus_req && !bus_we) begin
            unique case (bus_adr)
                3'd0: dat_o = prer[7:0];
                3'd1: dat_o = prer[15:8];
                3'd2: dat_o = ctr;
                3'd3: dat_o = rxr;
                3'd4: dat_o = sr;
                default: dat_o = 8'h00;
            endcase
        end
    end

    // -----------------------------------------------------------------
    //  Register write logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            cr   <= 8'h00;
            sr   <= 8'h00;
        end else begin
            //--- PRER ----------------------------------------------------
            if (bus_req && bus_we) begin
                unique case (bus_adr)
                    3'd0: prer[7:0]   <= bus_wdata;
                    3'd1: prer[15:8]  <= bus_wdata;
                    3'd2: ctr         <= bus_wdata;
                    3'd3: txr         <= bus_wdata;   // write transmit register
                    3'd4: begin
                        // write to CR
                        cr <= bus_wdata;
                        // IACK clears IF
                        if (bus_wdata[CR_IACK])
                            sr[SR_IF] <= 1'b0;
                    end
                    default: ;
                endcase
            end

            //--- Status register flags ------------------------------------
            // IF is set by command completion logic (see state machine)
            // AL is set by arbitration‑lost detection logic (see below)
            // BUSY, TIP are driven by the command state machine
            // RxACK is set after a read/write byte ACK phase
            ;
        end
    end

    // -----------------------------------------------------------------
    //  Clock divider – generates internal SCL phases (low/high)
    // -----------------------------------------------------------------
    logic [15:0] clk_div_cnt;
    logic        scl_int;               // internal SCL: 0 = low phase, 1 = high phase
    logic        scl_int_en;            // when 0 core releases line (high)

    // Phase toggle logic (respecting external stretch)
    always_ff @(posedge clk) begin
        if (rst) begin
            clk_div_cnt <= 16'd0;
            scl_int     <= 1'b1; // start high (released)
        end else if (ctr[CTR_EN]) begin
            if (clk_div_cnt == 16'd0) begin
                // toggle phase
                scl_int <= ~scl_int;
                clk_div_cnt <= prer; // count PRER (P = PRER+1, we count PRER then add 1 implicit)
            end else begin
                clk_div_cnt <= clk_div_cnt - 16'd1;
            end
        end else begin
            // core disabled – keep lines released, no counting
            scl_int     <= 1'b1;
            clk_div_cnt <= 16'd0;
        end
    end

    // -----------------------------------------------------------------
    //  Output drive logic
    // -----------------------------------------------------------------
    // scl_o is forced low during the low phase, otherwise released (1)
    always_comb begin
        scl_o = (ctr[CTR_EN] && !scl_int) ? 1'b0 : 1'b1;
    end

    // sda_o is driven by the command state machine; default is released
    logic sda_drv; // 0 = drive low, 1 = release
    always_comb begin
        sda_o = sda_drv ? 1'b1 : 1'b0;
    end

    // -----------------------------------------------------------------
    //  Command state machine
    // -----------------------------------------------------------------
    typedef enum logic [3:0] {
        CMD_IDLE,
        CMD_START,
        CMD_TX_BIT,
        CMD_TX_ACK,
        CMD_RX_BIT,
        CMD_RX_ACK,
        CMD_STOP,
        CMD_WAIT
    } cmd_state_t;

    cmd_state_t   cmd_state;
    logic [2:0]   bit_cnt;          // 0..7 for data bits
    logic [7:0]   tx_shift;         // shift register for transmitting
    logic [7:0]   rx_shift;         // shift register for receiving
    logic         ack_bit;          // ACK received from slave (0 = ACK)
    logic         arbitration_lost;
    logic         start_cond;       // pulse to indicate START generation
    logic         stop_cond;        // pulse to indicate STOP generation

    // -----------------------------------------------------------------
    //  Command start detection (when a new command is written)
    // -----------------------------------------------------------------
    logic new_command;
    always_comb new_command = bus_req && bus_we && (bus_adr == 3'd4) && (bus_wdata[CR_WR] ||
                                                                     bus_wdata[CR_RD] ||
                                                                     bus_wdata[CR_STO]);

    // -----------------------------------------------------------------
    //  Main command state machine
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_state      <= CMD_IDLE;
            sr[SR_BUSY]    <= 1'b0;
            sr[SR_TIP]     <= 1'b0;
            sr[SR_AL]      <= 1'b0;
            sda_drv        <= 1'b1; // released
            bit_cnt        <= 3'd0;
            tx_shift       <= 8'd0;
            rx_shift       <= 8'd0;
            ack_bit        <= 1'b1; // default NACK
            arbitration_lost <= 1'b0;
        end else if (!ctr[CTR_EN]) begin
            // core disabled – all lines released, clear state
            cmd_state      <= CMD_IDLE;
            sr[SR_BUSY]    <= 1'b0;
            sr[SR_TIP]     <= 1'b0;
            sda_drv        <= 1'b1;
        end else begin
            // ---------- arbitration loss detection ----------
            // Lost when we try to release (send 1) but the bus is low while SCL high
            if (scl_i && sda_o && !sda_i) begin
                arbitration_lost <= 1'b1;
            end

            // ---------- state transitions ----------
            case (cmd_state)
                CMD_IDLE: begin
                    sr[SR_BUSY] <= 1'b0;
                    sr[SR_TIP]  <= 1'b0;
                    if (new_command && !arbitration_lost) begin
                        // capture command bits
                        cr   <= bus_wdata;
                        // reset flags for new command
                        sr[SR_AL]      <= 1'b0;
                        sr[SR_RXACK]   <= 1'b1; // default no ACK yet
                        sr[SR_IF]      <= 1'b0;
                        // load shift register if write
                        if (bus_wdata[CR_WR]) tx_shift <= txr;
                        // load command bits
                        cmd_state <= (bus_wdata[CR_STA]) ? CMD_START : CMD_TX_BIT;
                        sr[SR_BUSY] <= 1'b1;
                        sr[SR_TIP]  <= 1'b1;
                    end
                end
                // ---- START condition ----
                CMD_START: begin
                    // generate START: SDA goes low while SCL high
                    if (scl_i && sda_drv) begin
                        sda_drv <= 1'b0; // pull SDA low
                    end else if (!scl_int) begin
                        // after SCL goes low, release SDA for data bits
                        sda_drv <= 1'b1; // release
                        bit_cnt <= 3'd7;
                        cmd_state <= (cr[CR_WR]) ? CMD_TX_BIT :
                                    (cr[CR_RD]) ? CMD_RX_BIT : CMD_STOP;
                    end
                end
                // ---- TRANSMIT DATA BIT ----
                CMD_TX_BIT: begin
                    // Drive data on SDA during SCL low
                    if (!scl_int) begin
                        sda_drv <= tx_shift[bit_cnt]; // drive current bit
                    end else if (scl_int) begin
                        // data sampled on rising edge – just wait
                        if (bit_cnt == 0) begin
                            cmd_state <= CMD_TX_ACK;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end
                // ---- TRANSMIT ACK BIT (from slave) ----
                CMD_TX_ACK: begin
                    // Release SDA, sample ACK from slave during 9th clock pulse
                    if (!scl_int) begin
                        sda_drv <= 1'b1; // release for ACK
                    end else if (scl_int) begin
                        ack_bit <= sda_i; // capture slave ACK (0 = ACK)
                        sr[SR_RXACK] <= sda_i; // 0 = ACK, 1 = NACK
                        // after ACK phase decide next step
                        if (cr[CR_STO]) begin
                            cmd_state <= CMD_STOP;
                        end else if (cr[CR_WR]) begin
                            // repeated write without STOP – stay low, next byte
                            bit_cnt <= 3'd7;
                            cmd_state <= CMD_TX_BIT;
                        end else if (cr[CR_RD]) begin
                            bit_cnt <= 3'd7;
                            cmd_state <= CMD_RX_BIT;
                        end else begin
                            cmd_state <= CMD_IDLE;
                        end
                    end
                end
                // ---- RECEIVE DATA BIT ----
                CMD_RX_BIT: begin
                    // Release SDA during write phase, sample slave during SCL high
                    if (!scl_int) begin
                        sda_drv <= 1'b1; // release line to let slave drive
                    end else if (scl_int) begin
                        // Sample data bit
                        rx_shift[bit_cnt] <= sda_i;
                        if (bit_cnt == 0) begin
                            cmd_state <= CMD_RX_ACK;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end
                // ---- SEND ACK/NACK AFTER READ ----
                CMD_RX_ACK: begin
                    // For the 9th pulse core drives ACK/NACK according to CR[ACK]
                    if (!scl_int) begin
                        sda_drv <= cr[CR_ACK]; // 0 = ACK (pull low), 1 = NACK (release)
                    end else if (scl_int) begin
                        // after ACK/NACK, store received byte
                        rxr <= rx_shift;
                        if (cr[CR_STO]) begin
                            cmd_state <= CMD_STOP;
                        end else begin
                            // stay in read mode for next byte (if master wishes)
                            cmd_state <= CMD_IDLE;
                        end
                    end
                end
                // ---- STOP condition ----
                CMD_STOP: begin
                    // Generate STOP: SDA rises while SCL high
                    if (scl_i && !sda_drv) begin
                        sda_drv <= 1'b1; // release SDA (rising)
                    end else if (scl_i && sda_drv) begin
                        // STOP complete
                        cmd_state <= CMD_IDLE;
                    end
                end
                // ---- WAIT (arbitration lost) ----
                CMD_WAIT: begin
                    // Release lines, wait for host to issue new command
                    sda_drv <= 1'b1;
                    if (new_command) begin
                        arbitration_lost <= 1'b0;
                        cmd_state <= CMD_IDLE;
                    end
                end
                default: cmd_state <= CMD_IDLE;
            endcase

            // ---------- arbitration loss handling ----------
            if (arbitration_lost) begin
                sr[SR_AL]   <= 1'b1;
                sr[SR_IF]   <= 1'b1;
                sr[SR_TIP]  <= 1'b0;
                sr[SR_BUSY] <= 1'b0;
                cmd_state   <= CMD_WAIT;
                sda_drv     <= 1'b1; // release both lines
            end

            // ---------- command completion ----------
            if (cmd_state == CMD_IDLE && sr[SR_TIP]) begin
                // command just finished
                sr[SR_IF]   <= 1'b1;
                sr[SR_TIP]  <= 1'b0;
                // BUSY remains high until STOP detected (handled in STOP state)
            end

            // ---------- BUSY flag ----------
            // BUSY is high from START until STOP on the bus
            if (cmd_state == CMD_STOP && scl_i && sda_i) begin
                sr[SR_BUSY] <= 1'b0;
            end
        end
    end

    // -----------------------------------------------------------------
    //  Interrupt output – IF && IEN (may be delayed up to 2 cycles)
    // -----------------------------------------------------------------
    logic if_dly1, if_dly2;
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o   <= 1'b0;
            if_dly1  <= 1'b0;
            if_dly2  <= 1'b0;
        end else begin
            if_dly1 <= sr[SR_IF];
            if_dly2 <= if_dly1;
            inta_o  <= (if_dly2 && ctr[CTR_IEN]) ? 1'b1 : 1'b0;
        end
    end

endmodule
