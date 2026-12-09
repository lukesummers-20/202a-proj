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
    //================================================================
    //  Register file
    //================================================================
    logic [15:0] prer;          // prescale register (P = prer+1)
    logic [7:0]  ctr;          // control register
    logic [7:0]  txr;          // transmit register (write only)
    logic [7:0]  rxr;          // receive register (read only)

    //----------------------------------------------------------------
    //  Status register bits (SR)
    //----------------------------------------------------------------
    logic        rxack;        // bit 7
    logic        busy;         // bit 6
    logic        al;           // bit 5
    logic        tip;          // bit 1
    logic        iflag;        // bit 0   (IF)
    //================================================================

    //================================================================
    //  Bus‑register read‑mux
    //================================================================
    always_comb begin
        unique case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = rxr;
            3'd4:   dat_o = {iflag, tip, 3'b0, al, busy, rxack};
            default: dat_o = 8'h00;
        endcase
    end

    //================================================================
    //  Register‑bus acknowledge (single‑cycle pulse)
    //================================================================
    logic ack_reg;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_reg <= 1'b0;
        end else begin
            ack_reg <= (cyc_i && stb_i && !ack_reg) ? 1'b1 : 1'b0;
        end
    end
    assign ack_o = ack_reg;

    //================================================================
    //  Register write logic
    //================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= 16'hFFFF;
            ctr  <= 8'h00;
            txr  <= 8'h00;
        end else begin
            if (cyc_i && stb_i && we_i) begin
                unique case (adr_i)
                    3'd0: prer[7:0]   <= dat_i;
                    3'd1: prer[15:8]  <= dat_i;
                    3'd2: ctr         <= dat_i;               // only EN (bit7) and IEN (bit6) are used
                    3'd3: txr         <= dat_i;               // write transmit register
                    3'd4: begin
                        // command register handling – see FSM below
                        // IACK is processed in the FSM as well
                    end
                    default: ; // no action for unused addresses
                endcase
            end
        end
    end

    //================================================================
    //  Command register latch
    //================================================================
    typedef struct packed {
        logic iack;
        logic [2:0] reserved; // bits 2:0 (must be 0)
        logic ack;   // bit3
        logic wr;    // bit4
        logic rd;    // bit5
        logic sto;   // bit6
        logic sta;   // bit7
    } cr_t;

    cr_t cr_latched;
    logic cmd_start; // one‑cycle pulse when a new command is accepted

    always_ff @(posedge clk) begin
        if (rst) begin
            cr_latched <= '0;
            cmd_start  <= 1'b0;
        end else begin
            cmd_start <= 1'b0;
            if (cyc_i && stb_i && we_i && adr_i == 3'd4) begin
                // latch command bits regardless of EN — FSM will ignore if EN=0
                cr_latched.iack    <= dat_i[0];
                cr_latched.reserved<= dat_i[3:1];
                cr_latched.ack     <= dat_i[3];
                cr_latched.wr      <= dat_i[4];
                cr_latched.rd      <= dat_i[5];
                cr_latched.sto     <= dat_i[6];
                cr_latched.sta     <= dat_i[7];
                // request command start if any of STA/WR/RD/STO is set and EN=1
                if (ctr[7] && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]))
                    cmd_start <= 1'b1;
            end
        end
    end

    //================================================================
    //  I2C clock generation (prescale based)
    //================================================================
    logic [$clog2(65536):0] prescale_cnt;
    logic                   scl_phase;      // 0 = low, 1 = high (generated by us)
    logic                   scl_phase_d;    // delayed version for edge detection

    always_ff @(posedge clk) begin
        if (rst) begin
            prescale_cnt <= '0;
            scl_phase    <= 1'b1;   // start high (released)
            scl_phase_d  <= 1'b1;
        end else begin
            if (prescale_cnt == prer) begin
                prescale_cnt <= '0;
                scl_phase    <= ~scl_phase;
            end else begin
                prescale_cnt <= prescale_cnt + 1'b1;
            end
            scl_phase_d <= scl_phase;
        end
    end

    // open‑drain output for SCL
    assign scl_o = scl_phase ? 1'b1 : 1'b0;   // release when high, drive low when low

    //================================================================
    //  Edge detectors (for SCL, SDA and our generated SCL phase)
    //================================================================
    logic scl_rise, scl_fall;
    logic sda_rise, sda_fall;
    logic prev_scl_i, prev_sda_i;

    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl_i <= 1'b1;
            prev_sda_i <= 1'b1;
        end else begin
            prev_scl_i <= scl_i;
            prev_sda_i <= sda_i;
        end
    end

    assign scl_rise =  (~prev_scl_i) & scl_i;
    assign scl_fall =   prev_scl_i  & (~scl_i);
    assign sda_rise = (~prev_sda_i) & sda_i;
    assign sda_fall =  prev_sda_i  & (~sda_i);

    //================================================================
    //  State machine for I2C transaction
    //================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,            // generate (repeated) START
        S_BIT_TX,           // transmit data bits (WR)
        S_ACK_RX,           // receive ACK after write
        S_BIT_RX,           // receive data bits (RD)
        S_ACK_TX,           // transmit ACK/NACK after read
        S_STOP,            // generate STOP
        S_DONE,            // command finished, set flags
        S_ARBIT_LOST      // arbitration lost handling
    } i2c_state_t;

    i2c_state_t state, next_state;

    // bit counter (7..0)
    logic [2:0] bitcnt;

    // internal data buffers
    logic [7:0] tx_shift;
    logic [7:0] rx_shift;

    // arbitration lost flag
    logic arbitration_lost;

    //----------------------------------------------------------------
    //  Next‑state combinational logic
    //----------------------------------------------------------------
    always_comb begin
        // default assignments
        next_state = state;
        case (state)
            S_IDLE: begin
                if (cmd_start) begin
                    // start transaction
                    next_state = S_START;
                end
            end
            S_START: begin
                // wait for a rising edge of our generated SCL phase after pulling SDA low
                if (scl_phase && scl_rise) begin
                    next_state = cr_latched.wr ? S_BIT_TX :
                                 cr_latched.rd ? S_BIT_RX :
                                 cr_latched.sto ? S_STOP   :
                                 S_DONE;
                end
            end
            S_BIT_TX: begin
                if (scl_fall) begin               // change data on falling edge
                    if (bitcnt == 3'd0)
                        next_state = S_ACK_RX;
                end
            end
            S_ACK_RX: begin
                if (scl_rise) begin               // sample ACK on rising edge
                    next_state = cr_latched.sto ? S_STOP : S_DONE;
                end
            end
            S_BIT_RX: begin
                if (scl_rise) begin               // sample data on rising edge
                    if (bitcnt == 3'd0)
                        next_state = S_ACK_TX;
                end
            end
            S_ACK_TX: begin
                if (scl_fall) begin               // drive ACK/NACK on falling edge
                    next_state = cr_latched.sto ? S_STOP : S_DONE;
                end
            end
            S_STOP: begin
                // wait for a rising edge of our SCL while SDA is high (stop condition)
                if (scl_phase && scl_rise) begin
                    next_state = S_DONE;
                end
            end
            S_DONE: begin
                // back to idle after one cycle
                next_state = S_IDLE;
            end
            S_ARBIT_LOST: begin
                // stay here until a new command is issued
                if (cmd_start) begin
                    next_state = S_START;
                end
            end
            default: next_state = S_IDLE;
        endcase
    end

    //================================================================
    //  Sequential state register
    //================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            bitcnt     <= 3'd7;
            tx_shift   <= 8'h00;
            rx_shift   <= 8'h00;
            sda_o      <= 1'b1;          // released
            rxack      <= 1'b0;
            tip        <= 1'b0;
            iflag      <= 1'b0;
            al         <= 1'b0;
            busy       <= 1'b0;
            arbitration_lost <= 1'b0;
        end else begin
            state <= next_state;
            //================================================================
            //  State‑specific actions
            //================================================================
            case (state)
                S_IDLE: begin
                    // release lines, clear temporary flags
                    sda_o <= 1'b1;
                    // update BUSY based on observed bus conditions
                    if (sda_fall && scl_i) busy <= 1'b1;      // START seen
                    if (sda_rise && scl_i) busy <= 1'b0;      // STOP seen
                end
                S_START: begin
                    // generate (repeated) START
                    // Ensure both lines released before pull SDA low
                    sda_o <= 1'b1;        // release first (in case of repeated start)
                    if (scl_i) sda_o <= 1'b0; // pull low while SCL high
                    // BUSY becomes 1 after start condition
                    busy <= 1'b1;
                end
                S_BIT_TX: begin
                    // load shift register on entry
                    if (bitcnt == 3'd7) begin
                        tx_shift <= txr;
                        bitcnt   <= 3'd7;
                    end
                    // drive data on falling edge of generated SCL
                    if (scl_fall) begin
                        sda_o <= tx_shift[bitcnt]; // 0 = pull low, 1 = release
                        if (bitcnt != 3'd0)
                            bitcnt <= bitcnt - 1'b1;
                    end
                end
                S_ACK_RX: begin
                    // release SDA during ACK clock
                    sda_o <= 1'b1;
                    if (scl_rise) begin
                        rxack <= sda_i; // 0 = ACK received
                        tip   <= 1'b0;
                    end
                end
                S_BIT_RX: begin
                    // release SDA for reading
                    sda_o <= 1'b1;
                    if (scl_rise) begin
                        rx_shift[bitcnt] <= sda_i;
                        if (bitcnt != 3'd0)
                            bitcnt <= bitcnt - 1'b1;
                    end
                    // after last bit, latch received byte
                    if (scl_rise && bitcnt == 3'd0) begin
                        rxr <= rx_shift;
                    end
                end
                S_ACK_TX: begin
                    // drive ACK/NACK bit (core's own ACK after a read)
                    if (scl_fall) begin
                        sda_o <= cr_latched.ack ? 1'b1 : 1'b0; // 0 = ACK, 1 = NACK
                    end
                end
                S_STOP: begin
                    // generate STOP: SDA low while SCL high, then release SDA while SCL high
                    if (scl_i) sda_o <= 1'b0; // pull low
                    if (scl_phase && scl_rise) begin
                        sda_o <= 1'b1;        // release to generate rising edge
                        busy  <= 1'b0;
                    end
                end
                S_DONE: begin
                    // command completed
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                    // clear IACK if set
                    if (cr_latched.iack) iflag <= 1'b0;
                end
                S_ARBIT_LOST: begin
                    // arbitration lost handling – lines released, flags set
                    sda_o <= 1'b1;
                    scl_o <= 1'b1;
                    al    <= 1'b1;
                    iflag <= 1'b1;
                    tip   <= 1'b0;
                    busy  <= 1'b0;
                end
                default: ;
            endcase

            //================================================================
            //  Arbitration loss detection (case 1)
            //================================================================
            if (scl_i && sda_o && !sda_i) begin
                // we tried to send a '1' but line is forced low by another master
                arbitration_lost <= 1'b1;
            end

            //================================================================
            //  Arbitration loss detection (case 2) – unexpected STOP
            //================================================================
            if (sda_rise && scl_i && !(state == S_STOP || state == S_DONE)) begin
                arbitration_lost <= 1'b1;
            end

            //================================================================
            //  Transition to arbitration lost state
            //================================================================
            if (arbitration_lost) begin
                state <= S_ARBIT_LOST;
                arbitration_lost <= 1'b0; // consume
            end
        end
    end

    //================================================================
    //  Interrupt output
    //================================================================
    assign inta_o = iflag && ctr[6]; // IF && IEN

endmodule
