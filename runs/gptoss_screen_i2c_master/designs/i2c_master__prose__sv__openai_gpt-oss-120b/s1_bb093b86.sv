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
    // ----------------------------------------------------------------------
    // Type definitions
    // ----------------------------------------------------------------------
    typedef struct packed {
        logic STA;
        logic STO;
        logic RD;
        logic WR;
        logic ACK;
        logic IACK;
    } cr_bits_t;

    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_SEND_BIT,
        S_SEND_ACK,
        S_RECV_BIT,
        S_RECV_ACK,
        S_STOP,
        S_DONE
    } i2c_state_t;

    // ----------------------------------------------------------------------
    // Registers
    // ----------------------------------------------------------------------
    // configuration / control registers
    logic [15:0] prer;        // prescale register
    logic [7:0]  ctr;         // control register (EN, IEN)
    logic [7:0]  txr;         // transmit register
    logic [7:0]  rxr;         // receive register

    // command handling
    cr_bits_t    pending_cmd;
    cr_bits_t    act_cmd;
    logic        cmd_pending;
    logic        cmd_active;

    // status bits
    logic        rxack;   // bit 7 of SR
    logic        busy;    // bit 6 of SR
    logic        al;      // arbitration lost bit 5 of SR
    logic        tip;     // bit 1 of SR
    logic        iflag;   // bit 0 of SR (interrupt flag)

    // internal SCL generation
    logic        scl_int;          // internal clock level (0=low,1=high)
    logic [15:0] scl_cnt;          // counter for each half‑period
    logic        scl_int_prev;
    logic        scl_rise;
    logic        scl_fall;

    // data line driver
    logic        sda_o_reg;        // internal driver for sda_o

    // bit counter for byte transfers
    logic [2:0]  bitcnt;

    // arbitration loss detection
    logic        arb_lost;

    // ----------------------------------------------------------------------
    // Output assignments
    // ----------------------------------------------------------------------
    assign scl_o = scl_int ? 1'b1 : 1'b0;   // release when high
    assign sda_o = sda_o_reg;              // open‑drain driver

    // ----------------------------------------------------------------------
    // SCL generator (open‑drain, with clock stretching)
    // ----------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_int       <= 1'b1;            // bus idle high
            scl_cnt       <= 16'd0;
            scl_int_prev  <= 1'b1;
            scl_rise      <= 1'b0;
            scl_fall      <= 1'b0;
        end else begin
            // edge detection
            scl_int_prev <= scl_int;
            scl_rise     <= ( scl_int && !scl_int_prev );
            scl_fall     <= ( !scl_int && scl_int_prev );

            // count down
            if (scl_cnt == 16'd0) begin
                // toggle phase (low ↔ high)
                if (scl_int == 1'b0) begin
                    // finished low, go high
                    scl_int <= 1'b1;
                    scl_cnt <= prer + 16'd1; // high period
                end else begin
                    // finished high, go low
                    scl_int <= 1'b0;
                    scl_cnt <= prer + 16'd1; // low period
                end
            end else begin
                if (scl_int == 1'b0) begin
                    // low phase always counts
                    scl_cnt <= scl_cnt - 16'd1;
                end else begin
                    // high phase counts only when bus not stretched
                    if (scl_i) begin
                        scl_cnt <= scl_cnt - 16'd1;
                    end else begin
                        scl_cnt <= scl_cnt; // wait for release
                    end
                end
            end
        end
    end

    // ----------------------------------------------------------------------
    // Bus register interface (simple Wishbone‑like)
    // ----------------------------------------------------------------------
    // default read data
    logic [7:0] bus_rdata;
    always_comb begin
        case (adr_i)
            3'd0: bus_rdata = prer[7:0];
            3'd1: bus_rdata = prer[15:8];
            3'd2: bus_rdata = ctr;
            3'd3: bus_rdata = rxr;
            3'd4: bus_rdata = {rxack, busy, al, 3'b0, tip, iflag};
            default: bus_rdata = 8'h00;
        endcase
    end

    // write handling and ack generation
    always_ff @(posedge clk) begin
        if (rst) begin
            // registers reset
            prer       <= 16'hFFFF;
            ctr        <= 8'h00;
            txr        <= 8'h00;
            rxr        <= 8'h00;
            // status bits
            rxack      <= 1'b1;
            busy       <= 1'b0;
            al         <= 1'b0;
            tip        <= 1'b0;
            iflag      <= 1'b0;
            // command handling
            pending_cmd <= '0;
            act_cmd    <= '0;
            cmd_pending<= 1'b0;
            cmd_active <= 1'b0;
            // bus interface
            ack_o      <= 1'b0;
            dat_o      <= 8'h00;
            inta_o     <= 1'b0;
            // drivers
            sda_o_reg  <= 1'b1;      // released
            arb_lost   <= 1'b0;
        end else begin
            // ------------------------------------------------------------------
            // Acknowledge generation (single cycle)
            // ------------------------------------------------------------------
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                // ----------------------------------------------------------------
                // Register write handling
                // ----------------------------------------------------------------
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]   <= dat_i;
                        3'd1: prer[15:8]  <= dat_i;
                        3'd2: begin
                                 ctr[7] <= dat_i[7]; // EN
                                 ctr[6] <= dat_i[6]; // IEN
                             end
                        3'd3: txr <= dat_i; // write transmit register
                        3'd4: begin
                                 // capture command bits
                                 pending_cmd.STA   <= dat_i[7];
                                 pending_cmd.STO   <= dat_i[6];
                                 pending_cmd.RD    <= dat_i[5];
                                 pending_cmd.WR    <= dat_i[4];
                                 pending_cmd.ACK   <= dat_i[3];
                                 pending_cmd.IACK  <= dat_i[0];

                                 // interrupt‑flag clear if IACK set
                                 if (dat_i[0]) iflag <= 1'b0;

                                 // command is valid only when core enabled (EN)
                                 if (ctr[7] && (dat_i[5] || dat_i[4] || dat_i[6] || dat_i[7])) begin
                                     cmd_pending <= 1'b1;
                                 end
                             end
                        default: ; // unused addresses
                    endcase
                end else begin
                    // read operation – data placed on dat_o
                    dat_o <= bus_rdata;
                end
            end else begin
                ack_o <= 1'b0;
            end

            // ------------------------------------------------------------------
            // Interrupt output
            // ------------------------------------------------------------------
            inta_o <= (iflag && ctr[6]);

            // ------------------------------------------------------------------
            // Command state machine
            // ------------------------------------------------------------------
            // Capture a new command
            if (!cmd_active && cmd_pending) begin
                // latch command and start processing
                act_cmd    <= pending_cmd;
                cmd_active <= 1'b1;
                cmd_pending<= 1'b0;
                tip        <= 1'b1;          // transfer in progress
                // decide initial state
                if (act_cmd.STA) begin
                    state <= S_START;
                    busy  <= 1'b1;
                end else if (act_cmd.WR) begin
                    state <= S_SEND_BIT;
                    bitcnt <= 3'd7;
                    busy  <= 1'b1;
                end else if (act_cmd.RD) begin
                    state <= S_RECV_BIT;
                    bitcnt <= 3'd7;
                    busy  <= 1'b1;
                end else if (act_cmd.STO) begin
                    state <= S_STOP;
                end else begin
                    // nothing to do
                    cmd_active <= 1'b0;
                    tip        <= 1'b0;
                    state      <= S_IDLE;
                end
            end else if (cmd_active) begin
                // -------------------- state machine --------------------
                case (state)
                    S_START: begin
                        // wait for SCL high, then pull SDA low to generate START
                        if (scl_int) begin
                            sda_o_reg <= 1'b0;            // pull low
                            if (scl_fall) begin           // after falling edge, we can release SDA for data
                                sda_o_reg <= 1'b1;        // release (repeated START handled implicitly)
                                // move to next phase according to command
                                if (act_cmd.WR) begin
                                    state  <= S_SEND_BIT;
                                    bitcnt <= 3'd7;
                                end else if (act_cmd.RD) begin
                                    state  <= S_RECV_BIT;
                                    bitcnt <= 3'd7;
                                end else if (act_cmd.STO) begin
                                    state <= S_STOP;
                                end else begin
                                    state <= S_DONE;
                                end
                            end
                        end
                    end
                    // ------- Transmit byte (WR) ----------
                    S_SEND_BIT: begin
                        // drive data during low phase
                        if (scl_fall) begin
                            sda_o_reg <= txr[bitcnt] ? 1'b1 : 1'b0;
                            // arbitration loss detection
                            if (txr[bitcnt] && (sda_i == 1'b0) && scl_int && scl_i) begin
                                arb_lost <= 1'b1;
                            end
                        end
                        if (scl_rise) begin
                            if (bitcnt == 0) begin
                                // after last data bit, go to ACK collection
                                state    <= S_SEND_ACK;
                                sda_o_reg <= 1'b1; // release for ACK slot
                            end else begin
                                bitcnt <= bitcnt - 1'b1;
                            end
                        end
                    end
                    S_SEND_ACK: begin
                        // ninth clock pulse – sample ACK from slave
                        if (scl_rise) begin
                            rxack <= sda_i;               // 0 = slave ACKed
                            // command may end here or continue with STOP
                            if (act_cmd.STO) begin
                                state <= S_STOP;
                            end else begin
                                state <= S_DONE;
                            end
                        end
                    end
                    // -------- Receive byte (RD) ----------
                    S_RECV_BIT: begin
                        // release SDA so slave can drive data
                        if (scl_fall) begin
                            sda_o_reg <= 1'b1;
                        end
                        if (scl_rise) begin
                            rxr[bitcnt] <= sda_i;
                            if (bitcnt == 0) begin
                                // after 8 bits, send ACK/NACK according to command ACK bit
                                state <= S_RECV_ACK;
                                if (act_cmd.ACK == 1'b0) begin
                                    sda_o_reg <= 1'b0; // ACK -> pull low
                                end else begin
                                    sda_o_reg <= 1'b1; // NACK -> release
                                end
                            end else begin
                                bitcnt <= bitcnt - 1'b1;
                            end
                        end
                    end
                    S_RECV_ACK: begin
                        // ninth clock pulse – drive ACK/NACK then release
                        if (scl_rise) begin
                            sda_o_reg <= 1'b1; // release after ACK bit
                            if (act_cmd.STO) begin
                                state <= S_STOP;
                            end else begin
                                state <= S_DONE;
                            end
                        end
                    end
                    // -------- Stop condition ----------
                    S_STOP: begin
                        // generate STOP: while SCL high, raise SDA
                        if (scl_int) begin
                            sda_o_reg <= 1'b1; // release (rising edge)
                            if (scl_rise) begin
                                state <= S_DONE;
                            end
                        end
                    end
                    S_DONE: begin
                        // command finished
                        tip   <= 1'b0;
                        if (arb_lost) begin
                            al    <= 1'b1;
                            iflag <= 1'b1;
                            busy  <= 1'b0;
                        end else begin
                            // normal completion
                            iflag <= 1'b1;
                            // BUSY cleared only if STOP was part of the command
                            if (act_cmd.STO) busy <= 1'b0;
                        end
                        // clean up
                        cmd_active <= 1'b0;
                        state      <= S_IDLE;
                        arb_lost   <= 1'b0;
                    end
                    default: begin
                        state <= S_IDLE;
                    end
                endcase

                // ----------------------------------------------------------------
                // Immediate arbitration‑loss handling (abort current command)
                // ----------------------------------------------------------------
                if (arb_lost) begin
                    cmd_active <= 1'b0;
                    tip        <= 1'b0;
                    busy       <= 1'b0;
                    al         <= 1'b1;
                    iflag      <= 1'b1;
                    state      <= S_IDLE;
                    sda_o_reg  <= 1'b1; // release bus
                end
            end
        end
    end

    // ----------------------------------------------------------------------
    // Internal state variable
    // ----------------------------------------------------------------------
    i2c_state_t state;

endmodule
