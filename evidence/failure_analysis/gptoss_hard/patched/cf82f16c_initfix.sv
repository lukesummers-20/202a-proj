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
    // --------------------------------------------------------------------
    // Register map
    // --------------------------------------------------------------------
    // bit positions
    localparam EN_BIT   = 7;
    localparam IEN_BIT  = 6;

    localparam STA_BIT  = 7;
    localparam STO_BIT  = 6;
    localparam RD_BIT   = 5;
    localparam WR_BIT   = 4;
    localparam ACK_BIT  = 3;
    localparam IACK_BIT = 0;

    // status bits (SR)
    localparam SR_RXACK = 7;
    localparam SR_BUSY  = 6;
    localparam SR_AL    = 5;
    localparam SR_TIP   = 1;
    localparam SR_IF    = 0;

    // --------------------------------------------------------------------
    // Registers
    // --------------------------------------------------------------------
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;          // control register
    logic [7:0]  txr;          // transmit register (write side)
    logic [7:0]  rxr;          // receive register (read side)
    logic [7:0]  cr_latch;     // latched command register
    logic [7:0]  sr;           // status register (read side)

    // --------------------------------------------------------------------
    // Bus handling (register read/write)
    // --------------------------------------------------------------------
    // one‑cycle acknowledge generation
    logic        access_start;
    logic        ack_reg;
    logic        prev_cyc_stb;

    always_ff @(posedge clk) begin
        if (rst) begin
            prev_cyc_stb <= 1'b0;
            ack_reg     <= 1'b0;
        end else begin
            prev_cyc_stb <= cyc_i && stb_i;
            access_start <= (cyc_i && stb_i && !prev_cyc_stb);
            ack_reg      <= access_start;
        end
    end
    assign ack_o = ack_reg;

    // write registers (effective on the first cycle of the access)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
            cr_latch <= 8'h00;
        end else if (access_start && we_i) begin
            unique case (adr_i)
                3'd0: prer[7:0]   <= dat_i;
                3'd1: prer[15:8]  <= dat_i;
                3'd2: ctr         <= dat_i & 8'hC0; // only EN and IEN are writable
                3'd3: txr         <= dat_i;
                3'd4: begin
                    // clear IF if IACK is set
                    if (dat_i[IACK_BIT]) sr[SR_IF] <= 1'b0;
                    // store command only when enabled
                    if (ctr[EN_BIT]) cr_latch <= dat_i;
                end
                default: ; // unused addresses
            endcase
        end
    end

    // read registers (data presented when ack_o is high)
    always_comb begin
        dat_o = 8'h00;
        if (cyc_i && stb_i && !we_i) begin
            unique case (adr_i)
                3'd0: dat_o = prer[7:0];
                3'd1: dat_o = prer[15:8];
                3'd2: dat_o = ctr;
                3'd3: dat_o = rxr;
                3'd4: dat_o = sr;
                default: dat_o = 8'h00;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Interrupt output
    // --------------------------------------------------------------------
    assign inta_o = sr[SR_IF] && ctr[IEN_BIT];

    // --------------------------------------------------------------------
    // Bus activity detection (START / STOP) – updates BUSY flag
    // --------------------------------------------------------------------
    logic sda_i_d, scl_i_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_i_d <= 1'b1;
            scl_i_d <= 1'b1;
        end else begin
            sda_i_d <= sda_i;
            scl_i_d <= scl_i;
        end
    end
    // start condition: SDA falls while SCL is high
    logic start_cond; assign start_cond = scl_i && sda_i_d && !sda_i;
    // stop condition: SDA rises while SCL is high
    logic stop_cond; assign stop_cond = scl_i && !sda_i_d && sda_i;

    // BUSY flag follows any start/stop on the bus
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[SR_BUSY] <= 1'b0;
        end else begin
            if (start_cond) sr[SR_BUSY] <= 1'b1;
            if (stop_cond ) sr[SR_BUSY] <= 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Core clock generation (derived from PRER)
    // --------------------------------------------------------------------
    logic [$clog2(65536)-1:0] clk_cnt;
    logic                      scl_phase; // 0 = low, 1 = high
    logic                      tick;      // one‑cycle pulse at each edge of SCL

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt   <= 0;
            scl_phase <= 1'b1; // idle high
            tick      <= 1'b0;
        end else begin
            if (clk_cnt == 0) begin
                // toggle SCL phase
                scl_phase <= ~scl_phase;
                tick      <= 1'b1;
                clk_cnt   <= prer; // PRER+1 cycles counted by the reload value = PRER
            end else begin
                tick <= 1'b0;
                // during a high phase the master must wait for the line to be released
                if (scl_phase && (scl_i == 1'b0))
                    clk_cnt <= clk_cnt; // hold (clock stretching)
                else
                    clk_cnt <= clk_cnt - 1;
            end
        end
    end

    // drive the I2C clock line (open‑drain)
    always_comb begin
        // master drives low during low phase, releases otherwise
        scl_o = (scl_phase == 1'b0) ? 1'b0 : 1'b1;
    end

    // --------------------------------------------------------------------
    // Command handling – FSM
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_TX,
        S_TX_ACK,
        S_RX,
        S_RX_ACK,
        S_STOP,
        S_DONE
    } fsm_state_t;

    fsm_state_t state, state_next;
    logic [2:0]  bit_cnt;       // counts bits 7..0
    logic [7:0]  tx_shift;      // byte being transmitted
    logic [7:0]  rx_shift;      // byte being received
    logic        start_cmd;     // flag that a command is pending

    // latch command bits when a new command becomes visible
    always_ff @(posedge clk) begin
        if (rst) begin
            start_cmd <= 1'b0;
        end else if (access_start && we_i && (adr_i == 3'd4) && ctr[EN_BIT]) begin
            start_cmd <= 1'b1; // a command (STA/WR/RD/STO) has been written
        end else begin
            start_cmd <= 1'b0;
        end
    end

    // state transition (only on SCL edges)
    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            sr[SR_TIP] <= 1'b0;
            sr[SR_IF]  <= 1'b0;
            sr[SR_AL]  <= 1'b0;
            sda_o    <= 1'b1;      // release data line
            tx_shift <= 8'h00;
            rx_shift <= 8'h00;
            bit_cnt  <= 3'd7;
        end else if (tick) begin
            // default: stay in current state
            state_next = state;
            // -----------------------------------------------------------------
            // Arbitration loss detection (case 1)
            // -----------------------------------------------------------------
            if ( (state != S_IDLE) && scl_i && sda_o && (sda_i == 1'b0) ) begin
                // we tried to send a '1' but the bus is low
                sr[SR_AL]  <= 1'b1;
                sr[SR_IF]  <= 1'b1;
                sr[SR_TIP] <= 1'b0;
                state_next <= S_IDLE;
                sda_o      <= 1'b1;
                // lines are released automatically by SCL driver logic
            end
            // -----------------------------------------------------------------
            // Arbitration loss detection (case 2) – unexpected STOP
            // -----------------------------------------------------------------
            else if (stop_cond && (state != S_STOP) && (state != S_IDLE)) begin
                sr[SR_AL]  <= 1'b1;
                sr[SR_IF]  <= 1'b1;
                sr[SR_TIP] <= 1'b0;
                state_next <= S_IDLE;
                sda_o      <= 1'b1;
            end
            else begin
                unique case (state)
                    S_IDLE: begin
                        if (start_cmd) begin
                            // capture command bits
                            sr[SR_TIP] <= 1'b1;
                            tx_shift   <= txr;
                            bit_cnt    <= 3'd7;
                            // clear AL on a new start command
                            if (cr_latch[STA_BIT])
                                sr[SR_AL] <= 1'b0;
                            // decide next state
                            if (cr_latch[STA_BIT]) begin
                                // generate START – pull SDA low while SCL is high
                                sda_o    <= 1'b0;
                                state_next = S_START;
                            end else if (cr_latch[WR_BIT]) begin
                                // start transmitting first data bit
                                sda_o    <= tx_shift[7];
                                state_next = S_TX;
                            end else if (cr_latch[RD_BIT]) begin
                                // start a read – release SDA line
                                sda_o    <= 1'b1;
                                state_next = S_RX;
                            end else if (cr_latch[STO_BIT]) begin
                                // STOP only
                                sda_o    <= 1'b0; // ensure data low before stop
                                state_next = S_STOP;
                            end else begin
                                // nothing to do
                                sr[SR_TIP] <= 1'b0;
                            end
                        end
                    end
                    S_START: begin
                        // after the falling edge (SDA low) release SDA while keeping SCL high
                        sda_o    <= 1'b1;
                        // proceed with the rest of the command
                        if (cr_latch[WR_BIT]) begin
                            sda_o    <= tx_shift[7];
                            state_next = S_TX;
                        end else if (cr_latch[RD_BIT]) begin
                            sda_o    <= 1'b1;
                            state_next = S_RX;
                        end else if (cr_latch[STO_BIT]) begin
                            // only START followed by STOP
                            sda_o    <= 1'b0; // keep SDA low for STOP generation
                            state_next = S_STOP;
                        end else begin
                            state_next = S_IDLE;
                        end
                    end
                    // -----------------------------------------------------------------
                    // Transmit a byte (master drives data)
                    // -----------------------------------------------------------------
                    S_TX: begin
                        // data line already set during low phase; now we are in high phase
                        if (scl_phase) begin // high phase just completed
                            if (bit_cnt == 0) begin
                                // last bit transmitted – release data line for ACK
                                sda_o    <= 1'b1;
                                state_next = S_TX_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                                sda_o   <= tx_shift[bit_cnt-1];
                                // stay in S_TX for next clock cycle
                            end
                        end
                    end
                    // -----------------------------------------------------------------
                    // Receive ACK after a write
                    // -----------------------------------------------------------------
                    S_TX_ACK: begin
                        if (scl_phase) begin // high phase – sample ACK
                            sr[SR_RXACK] <= sda_i; // 0 = ACK, 1 = NACK
                            if (cr_latch[STO_BIT]) begin
                                // generate STOP next
                                sda_o    <= 1'b0; // pull low before STOP
                                state_next = S_STOP;
                            end else begin
                                // command finished
                                state_next = S_DONE;
                            end
                        end
                    end
                    // -----------------------------------------------------------------
                    // Receive a byte (master releases data line)
                    // -----------------------------------------------------------------
                    S_RX: begin
                        if (scl_phase) begin // high phase – sample data bit
                            rx_shift[bit_cnt] <= sda_i;
                            if (bit_cnt == 0) begin
                                // all 8 bits received – send ACK/NACK
                                sda_o <= (cr_latch[ACK_BIT]) ? 1'b1 : 1'b0; // ACK=0 pulls low
                                state_next = S_RX_ACK;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                                // keep SDA released during low phase
                            end
                        end else begin
                            // low phase – ensure SDA released
                            sda_o <= 1'b1;
                        end
                    end
                    // -----------------------------------------------------------------
                    // Transmit ACK after a read
                    // -----------------------------------------------------------------
                    S_RX_ACK: begin
                        if (scl_phase) begin // high phase – ACK bit duration finished
                            if (cr_latch[STO_BIT]) begin
                                sda_o    <= 1'b0; // keep low for STOP generation
                                state_next = S_STOP;
                            end else begin
                                state_next = S_DONE;
                            end
                        end else begin
                            // keep SDA as set for the ninth clock pulse
                        end
                    end
                    // -----------------------------------------------------------------
                    // Generate STOP condition
                    // -----------------------------------------------------------------
                    S_STOP: begin
                        if (scl_phase) begin
                            // high phase – release SDA to create rising edge while SCL high
                            sda_o    <= 1'b1;
                            state_next = S_DONE;
                        end else begin
                            // low phase – ensure SDA low, SCL already released (high will follow)
                            sda_o    <= 1'b0;
                        end
                    end
                    // -----------------------------------------------------------------
                    // Command completed – update status bits
                    // -----------------------------------------------------------------
                    S_DONE: begin
                        sr[SR_TIP] <= 1'b0;
                        sr[SR_IF]  <= 1'b1;
                        // capture received byte (if any)
                        rxr        <= rx_shift;
                        // release lines
                        sda_o      <= 1'b1;
                        state_next <= S_IDLE;
                    end
                    default: state_next = S_IDLE;
                endcase
            end
            // commit next state
            state <= state_next;
        end
    end

    // --------------------------------------------------------------------
    // Ensure open‑drain outputs are released when not actively driven
    // --------------------------------------------------------------------
    // (scl_o is driven by the phase logic above; sda_o is driven by the FSM)

endmodule
