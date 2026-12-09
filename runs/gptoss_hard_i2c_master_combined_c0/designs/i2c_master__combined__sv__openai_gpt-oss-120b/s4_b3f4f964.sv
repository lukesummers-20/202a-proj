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

    // -------------------------------------------------------------------------
    //  Register definitions
    // -------------------------------------------------------------------------
    logic [15:0] prer;               // prescale (PRER)
    logic [7:0]  ctr;                // control (CTR)
    logic [7:0]  txr;                // transmit register
    logic [7:0]  rxr;                // receive register (read only)

    // -------------------------------------------------------------------------
    //  Status bits (SR)
    // -------------------------------------------------------------------------
    logic        rxack;              // bit7 – acknowledge from slave after WR
    logic        busy;               // bit6 – bus busy
    logic        al;                 // bit5 – arbitration lost
    logic        tip;                // bit1 – transfer in progress
    logic        iflag;              // bit0 – interrupt flag

    // -------------------------------------------------------------------------
    //  Command latch
    // -------------------------------------------------------------------------
    typedef struct packed {
        logic sta;
        logic sto;
        logic rd;
        logic wr;
        logic ack;                 // ACK bit for a read command
    } cmd_t;

    cmd_t        cmd_reg;           // latched command
    logic        cmd_pending;       // command waiting to be executed

    // -------------------------------------------------------------------------
    //  Acknowledge generation for the register bus
    // -------------------------------------------------------------------------
    logic ack_reg;
    always_ff @(posedge clk) begin
        if (rst)
            ack_reg <= 1'b0;
        else if (cyc_i && stb_i && !ack_reg)
            ack_reg <= 1'b1;                // one‑cycle ack on first sight
        else
            ack_reg <= 1'b0;
    end
    assign ack_o = ack_reg;

    // -------------------------------------------------------------------------
    //  Read data multiplexer
    // -------------------------------------------------------------------------
    always_comb begin
        dat_o = 8'h00;
        if (!we_i && ack_reg) begin
            unique case (adr_i)
                3'd0: dat_o = prer[7:0];
                3'd1: dat_o = prer[15:8];
                3'd2: dat_o = ctr;
                3'd3: dat_o = rxr;
                3'd4: dat_o = {rxack, busy, al, 3'b0, tip, iflag};
                default: dat_o = 8'h00;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    //  Register write handling (effects take place on the same cycle as ack)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer        <= 16'hFFFF;
            ctr         <= 8'h00;
            txr         <= 8'h00;
            // status bits
            rxack       <= 1'b0;
            busy        <= 1'b0;
            al          <= 1'b0;
            tip         <= 1'b0;
            iflag       <= 1'b0;
            // command latch
            cmd_reg     <= '0;
            cmd_pending <= 1'b0;
        end else if (cyc_i && stb_i && !ack_reg) begin
            if (we_i) begin
                unique case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;                     // PRER low byte
                    3'd1: prer[15:8]  <= dat_i;                     // PRER high byte
                    3'd2: ctr         <= dat_i & 8'hC0;              // only EN & IEN bits
                    3'd3: txr         <= dat_i;                     // TXR
                    3'd4: begin                                     // CR
                        // IACK clears interrupt flag
                        if (dat_i[0])
                            iflag <= 1'b0;

                        // Latch the command bits (except IACK) if core is enabled
                        if (ctr[7]) begin
                            cmd_reg.sta <= dat_i[7];
                            cmd_reg.sto <= dat_i[6];
                            cmd_reg.rd  <= dat_i[5];
                            cmd_reg.wr  <= dat_i[4];
                            cmd_reg.ack <= dat_i[3];
                        end else begin
                            // core disabled – ignore command bits
                            cmd_reg <= '0;
                        end

                        // Determine whether a new command needs to be started
                        if (ctr[7] && (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                            cmd_pending <= 1'b1;
                            // TIP is set only for read/write commands (not pure STOP)
                            tip <= (dat_i[5] | dat_i[4]);
                        end
                    end
                    default: ; // no action for unused addresses
                endcase
            end
        end
    end

    // -------------------------------------------------------------------------
    //  Simple prescaler – generates half‑periods for SCL
    // -------------------------------------------------------------------------
    logic [$clog2(16'hFFFF):0] prescale_cnt;   // enough bits for max PRER
    logic                      scl_phase;    // 0 = low, 1 = high

    // Count P = PRER + 1 clock cycles for each half‑phase
    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= 0;
            scl_phase    <= 1'b0;               // start with low phase
        end else begin
            if (scl_phase == 1'b0) begin
                // low phase – count up to PRER, then try to go high
                if (prescale_cnt == prer) begin
                    // wait for external clock line to be released (stretching)
                    if (scl_i) begin
                        scl_phase    <= 1'b1;
                        prescale_cnt <= 0;
                    end else begin
                        prescale_cnt <= prescale_cnt; // hold low until line releases
                    end
                end else begin
                    prescale_cnt <= prescale_cnt + 1;
                end
            end else begin
                // high phase – count up to PRER, then go low
                if (prescale_cnt == prer) begin
                    scl_phase    <= 1'b0;
                    prescale_cnt <= 0;
                end else begin
                    prescale_cnt <= prescale_cnt + 1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    //  Default open‑drain drivers
    // -------------------------------------------------------------------------
    assign scl_o = (scl_phase) ? 1'b1 : 1'b0;   // release during high phase
    assign sda_o = 1'b1;                       // released unless overridden

    // -------------------------------------------------------------------------
    //  Arbitration loss detection (case 1)
    // -------------------------------------------------------------------------
    // When we release SDA (trying to send a '1') but see SDA pulled low while SCL is high
    logic arb_lost_case1;
    assign arb_lost_case1 = (sda_o == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1) && tip;

    // -------------------------------------------------------------------------
    //  FSM – command execution
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_START,
        S_WR_BIT,
        S_WR_ACK,
        S_RD_BIT,
        S_RD_ACK,
        S_STOP,
        S_ARB_LOST
    } fsm_state_t;

    fsm_state_t state, nxt_state;
    logic [2:0] bit_cnt;               // bit index 0‑7
    logic [7:0] shift_reg;            // shift register for TX/RX

    // -------------------------------------------------------------------------
    //  Next‑state combinational logic
    // -------------------------------------------------------------------------
    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE: begin
                if (arb_lost_case1) begin
                    nxt_state = S_ARB_LOST;
                end else if (cmd_pending && ctr[7]) begin
                    // command pending – start according to bits
                    if (cmd_reg.sta) begin
                        nxt_state = S_START;
                    end else if (cmd_reg.wr) begin
                        // direct write without START (should not happen per spec)
                        nxt_state = S_WR_BIT;
                    end else if (cmd_reg.rd) begin
                        nxt_state = S_RD_BIT;
                    end else if (cmd_reg.sto) begin
                        nxt_state = S_STOP;
                    end
                end
            end
            S_START: begin
                // START condition done in one high‑phase; advance next cycle
                if (scl_phase) begin
                    // after we have generated START, go to next stage
                    if (cmd_reg.wr)      nxt_state = S_WR_BIT;
                    else if (cmd_reg.rd) nxt_state = S_RD_BIT;
                    else if (cmd_reg.sto) nxt_state = S_STOP;
                    else                 nxt_state = S_IDLE;
                end
            end
            S_WR_BIT: begin
                // Transmit 8 data bits, MSB first
                if (scl_phase) begin
                    // after high phase, move to next bit
                    if (bit_cnt == 3'd7) begin
                        nxt_state = S_WR_ACK;      // ninth clock pulse
                    end else begin
                        nxt_state = S_WR_BIT;
                    end
                end
            end
            S_WR_ACK: begin
                // Ninth pulse – release SDA and sample ACK
                if (scl_phase) begin
                    nxt_state = (cmd_reg.sto) ? S_STOP : S_IDLE;
                end
            end
            S_RD_BIT: begin
                // Receive 8 bits
                if (scl_phase) begin
                    if (bit_cnt == 3'd7) begin
                        nxt_state = S_RD_ACK;
                    end else begin
                        nxt_state = S_RD_BIT;
                    end
                end
            end
            S_RD_ACK: begin
                // Send ACK/NACK after read
                if (scl_phase) begin
                    nxt_state = (cmd_reg.sto) ? S_STOP : S_IDLE;
                end
            end
            S_STOP: begin
                // Generate STOP condition; after high phase go idle
                if (scl_phase) begin
                    nxt_state = S_IDLE;
                end
            end
            S_ARB_LOST: begin
                // Stay in arbitration‑lost state until a new command is written
                if (cmd_pending) begin
                    nxt_state = S_IDLE;   // new command will be fetched in next cycle
                end
            end
            default: nxt_state = S_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    //  Sequential state register and bit counter
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'h00;
            // status bits reset (already handled above)
        end else begin
            state <= nxt_state;

            // bit counter handling
            if (state == S_WR_BIT || state == S_RD_BIT) begin
                if (!scl_phase) begin
                    // during low phase we prepare next bit
                    bit_cnt <= bit_cnt + 1'b1;
                end
            end else begin
                bit_cnt <= 3'd0;
            end

            // Load shift register at start of write or read
            if (state == S_IDLE && cmd_pending && cmd_reg.wr) begin
                shift_reg <= txr;
            end
            if (state == S_IDLE && cmd_pending && cmd_reg.rd) begin
                shift_reg <= 8'h00; // placeholder; will be filled bit by bit
            end

            // Capture received bits
            if (state == S_RD_BIT && scl_phase && sda_i !== 1'bx) begin
                shift_reg[7-bit_cnt] <= sda_i;
            end

            // After receive complete, store byte
            if (state == S_RD_ACK && scl_phase) begin
                rxr <= shift_reg;
            end

            // Write back transmitted byte shift-out
            if (state == S_WR_BIT && !scl_phase) begin
                // drive SDA with MSB first
                unique case (bit_cnt)
                    3'd0: sda_o <= shift_reg[7];
                    3'd1: sda_o <= shift_reg[6];
                    3'd2: sda_o <= shift_reg[5];
                    3'd3: sda_o <= shift_reg[4];
                    3'd4: sda_o <= shift_reg[3];
                    3'd5: sda_o <= shift_reg[2];
                    3'd6: sda_o <= shift_reg[1];
                    3'd7: sda_o <= shift_reg[0];
                    default: sda_o <= 1'b1;
                endcase
            end

            // Ninth pulse – release SDA and sample ACK
            if (state == S_WR_ACK && scl_phase) begin
                sda_o <= 1'b1; // release
                rxack <= sda_i; // ACK from slave (0 = ack)
            end

            // Generate ACK/NACK after read
            if (state == S_RD_ACK && !scl_phase) begin
                // drive SDA according to cmd_reg.ack (0 = ack, 1 = NACK)
                sda_o <= cmd_reg.ack ? 1'b1 : 1'b0;
            end
            if (state == S_RD_ACK && scl_phase) begin
                sda_o <= 1'b1; // release after ninth pulse
            end

            // START condition generation
            if (state == S_START && !scl_phase) begin
                // ensure both lines released first, then pull SDA low while SCL high
                sda_o <= 1'b0; // pull low – START edge
            end
            if (state == S_START && scl_phase) begin
                sda_o <= 1'b1; // release after START (clock still high)
            end

            // STOP condition generation
            if (state == S_STOP && !scl_phase) begin
                // data line low before clock rises (already low from previous)
                sda_o <= 1'b0;
            end
            if (state == S_STOP && scl_phase) begin
                // raise SDA while SCL high – STOP edge
                sda_o <= 1'b1;
            end

            // Arbitration lost handling (both cases)
            if (arb_lost_case1 || (state == S_ARB_LOST && !scl_phase)) begin
                // release both lines within 4 cycles (here immediate)
                sda_o <= 1'b1;
                // scl_o will be released by prescaler logic (high phase)
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
                busy  <= 1'b0;
            end

            // BUSY flag – set on any START condition seen on the bus
            if (state == S_START && scl_phase) begin
                busy <= 1'b1;
            end
            // Clear BUSY on STOP condition
            if (state == S_STOP && scl_phase) begin
                busy <= 1'b0;
            end

            // Command completion – set IF flag
            if (state == S_WR_ACK && scl_phase && !cmd_reg.sto) begin
                iflag <= 1'b1;
                tip   <= 1'b0;
            end
            if (state == S_RD_ACK && scl_phase && !cmd_reg.sto) begin
                iflag <= 1'b1;
                tip   <= 1'b0;
            end
            if (state == S_STOP && scl_phase) begin
                iflag <= 1'b1;
                tip   <= 1'b0;
            end

            // Clear pending command after it has been taken
            if (state != S_IDLE) begin
                cmd_pending <= 1'b0;
            end

            // Clear AL on a new START command (as per spec)
            if (state == S_IDLE && cmd_pending && cmd_reg.sta) begin
                al <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    //  Interrupt output – IF && IEN (may be delayed up to 2 cycles, modelled here)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst)
            inta_o <= 1'b0;
        else
            inta_o <= (iflag && ctr[6]);
    end

endmodule
