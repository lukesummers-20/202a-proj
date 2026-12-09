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
    // Register definitions
    // --------------------------------------------------------------------
    // PRER – prescale register (16‑bit)
    logic [7:0] prer_lo, prer_hi;
    // Control register
    logic [7:0] ctr;               // bit7 EN, bit6 IEN
    // Transmit / Receive registers
    logic [7:0] txr, rxr;
    // Status register (read only)
    logic [7:0] sr;

    // --------------------------------------------------------------------
    // Bus interface – acknowledge & read data
    // --------------------------------------------------------------------
    logic access;               // cyc_i && stb_i
    assign access = cyc_i && stb_i;

    logic ack_reg;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_reg <= 1'b0;
        end else begin
            if (access && !ack_reg)
                ack_reg <= 1'b1;      // raise on first cycle of access
            else
                ack_reg <= 1'b0;      // otherwise low
        end
    end
    assign ack_o = ack_reg;

    // Read data multiplexer
    logic [7:0] read_data;
    always_comb begin
        case (adr_i)
            3'd0:   read_data = prer_lo;
            3'd1:   read_data = prer_hi;
            3'd2:   read_data = ctr;
            3'd3:   read_data = rxr;          // read receive register
            3'd4:   read_data = sr;           // status register
            default:read_data = 8'h00;
        endcase
    end
    assign dat_o = read_data;

    // --------------------------------------------------------------------
    // Command register handling
    // --------------------------------------------------------------------
    // Latched command (valid only while a command is active)
    typedef struct packed {
        logic       STA;
        logic       STO;
        logic       RD;
        logic       WR;
        logic       ACK;      // used only for RD
        logic       IACK;    // interrupt acknowledge
    } cr_bits_t;

    cr_bits_t  cr_latched;
    logic      cmd_active;          // TIP (transfer in progress)
    logic      cmd_start;           // indicates a newly written command

    // --------------------------------------------------------------------
    // Register write logic (synchronous to clk)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_lo      <= 8'hFF;
            prer_hi      <= 8'hFF;
            ctr          <= 8'h00;
            txr          <= 8'h00;
            rxr          <= 8'h00;
            cr_latched   <= '0;
            cmd_active   <= 1'b0;
            cmd_start    <= 1'b0;
        end else if (access && we_i) begin
            case (adr_i)
                3'd0: prer_lo <= dat_i;                       // PRER low byte
                3'd1: prer_hi <= dat_i;                       // PRER high byte
                3'd2: ctr     <= dat_i & 8'hC0;               // only EN and IEN are writable
                3'd3: txr     <= dat_i;                       // TXR write
                3'd4: begin                                   // CR write
                        // interrupt acknowledge clears IF (bit0 of SR)
                        if (dat_i[0]) begin
                            sr[0] <= 1'b0; // clear IF
                        end
                        // latch command bits if any command bits are set and EN is active
                        if ((dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4] | dat_i[3]) && ctr[7]) begin
                            cr_latched.STA   <= dat_i[7];
                            cr_latched.STO   <= dat_i[6];
                            cr_latched.RD    <= dat_i[5];
                            cr_latched.WR    <= dat_i[4];
                            cr_latched.ACK   <= dat_i[3];
                            cr_latched.IACK  <= 1'b0; // not a command bit
                            cmd_active       <= 1'b1; // set TIP
                            cmd_start        <= 1'b1; // start processing
                        end else begin
                            // only IACK (no command) – nothing else to do
                            cr_latched      <= '0;
                            cmd_start       <= 1'b0;
                        end
                     end
                default: ; // unused addresses
            endcase
        end else begin
            cmd_start <= 1'b0; // clear start pulse after one cycle
        end
    end

    // --------------------------------------------------------------------
    // Clock divider for I2C timing (derived from PRER)
    // --------------------------------------------------------------------
    logic [15:0] prer;               // combined PRER
    assign prer = {prer_hi, prer_lo};

    // Counter generates a toggle every (prer+1) cycles – one half period
    logic [15:0] clk_cnt;
    logic        scl_int;           // internal SCL level before open‑drain (0=low,1=high)
    logic        scl_int_next;
    logic        scl_tick;           // single‑cycle pulse when phase changes

    always_ff @(posedge clk) begin
        if (rst) begin
            clk_cnt   <= 16'd0;
            scl_int   <= 1'b1;          // idle state – released (high)
            scl_tick  <= 1'b0;
        end else begin
            // Phase change logic – ignore stretching for simplicity
            if (clk_cnt == prer) begin
                clk_cnt  <= 16'd0;
                scl_int  <= ~scl_int;   // toggle phase
                scl_tick <= 1'b1;
            end else begin
                clk_cnt  <= clk_cnt + 16'd1;
                scl_tick <= 1'b0;
            end
        end
    end

    // Open‑drain output: 0 pulls low, 1 releases
    assign scl_o = scl_int ? 1'b1 : 1'b0;

    // --------------------------------------------------------------------
    // Master state machine – handles START, BYTE TX/RX, STOP
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        M_IDLE,
        M_START,
        M_TX_BIT,
        M_TX_ACK,
        M_RX_BIT,
        M_RX_ACK,
        M_STOP,
        M_DONE
    } mstate_t;

    mstate_t   mstate, mstate_nxt;
    logic [2:0] bit_cnt;            // 0‑7 bits
    logic [7:0] shift_reg;         // temp shift register for TX/RX
    logic       sda_drv;            // desired driver value (0 low, 1 release)
    logic       arb_lost;           // arbitration lost flag
    logic       rx_ack_bit;         // captured ACK/NACK after TX

    // default combinational assignments
    always_comb begin
        // defaults
        mstate_nxt   = mstate;
        sda_drv      = 1'b1;            // release data line
        bit_cnt      = 3'd0;
        shift_reg    = 8'h00;
        arb_lost     = 1'b0;
        rx_ack_bit   = 1'b1;            // NACK by default
        // State transitions driven by scl_tick
        if (scl_tick) begin
            case (mstate)
                M_IDLE: begin
                    if (cmd_start) begin
                        // start of a command
                        if (cr_latched.STA)
                            mstate_nxt = M_START;
                        else if (cr_latched.WR)
                            mstate_nxt = M_TX_BIT;
                        else if (cr_latched.RD)
                            mstate_nxt = M_RX_BIT;
                        else if (cr_latched.STO)
                            mstate_nxt = M_STOP;
                    end
                end
                M_START: begin
                    // start condition is generated by pulling SDA low while SCL high
                    // After one full clock cycle we move to next operation
                    if (cr_latched.WR)   mstate_nxt = M_TX_BIT;
                    else if (cr_latched.RD) mstate_nxt = M_RX_BIT;
                    else if (cr_latched.STO) mstate_nxt = M_STOP;
                    else mstate_nxt = M_IDLE;
                end
                M_TX_BIT: begin
                    // Transmit bits MSB first, drive SDA during low phase
                    if (bit_cnt == 3'd7) begin
                        mstate_nxt = M_TX_ACK; // after last bit go to ACK
                    end else begin
                        // stay in TX_BIT, bit counter will be incremented below
                    end
                end
                M_TX_ACK: begin
                    // Release SDA for ACK bit, sample sda_i while SCL high
                    // Capture ACK (0 = ACKed)
                    mstate_nxt = M_DONE;
                end
                M_RX_BIT: begin
                    // Release SDA (input) during low phase, sample during high
                    if (bit_cnt == 3'd7) begin
                        mstate_nxt = M_RX_ACK;
                    end else begin
                        // stay in RX_BIT
                    end
                end
                M_RX_ACK: begin
                    // Send ACK/NACK according to CR.ACK bit
                    mstate_nxt = M_DONE;
                end
                M_STOP: begin
                    // generate STOP condition (release SDA while SCL high)
                    mstate_nxt = M_DONE;
                end
                M_DONE: begin
                    mstate_nxt = M_IDLE;
                end
                default: mstate_nxt = M_IDLE;
            endcase
        end
    end

    // Sequential state update and counters
    always_ff @(posedge clk) begin
        if (rst) begin
            mstate      <= M_IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'h00;
            sda_o       <= 1'b1;            // release data line
            arb_lost    <= 1'b0;
        end else begin
            mstate <= mstate_nxt;

            // Default driver release each cycle; may be overridden below
            sda_o <= 1'b1;

            case (mstate)
                M_IDLE: begin
                    // nothing
                end
                M_START: begin
                    // Pull SDA low while SCL is high
                    if (scl_int) begin
                        sda_o <= 1'b0;    // drive low -> start condition
                    end
                end
                M_TX_BIT: begin
                    // Drive data during low phase
                    if (!scl_int) begin
                        // low phase – set SDA to current bit
                        sda_o <= txr[7-bit_cnt] ? 1'b1 : 1'b0;
                    end else begin
                        // high phase – sample for arbitration if we released (bit = 1)
                        if (txr[7-bit_cnt] == 1'b1 && sda_i == 1'b0) begin
                            arb_lost <= 1'b1;
                        end
                    end
                    // Increment bit counter on high-to-low transition
                    if (scl_tick && scl_int) begin
                        if (bit_cnt < 3'd7) bit_cnt <= bit_cnt + 3'd1;
                    end
                end
                M_TX_ACK: begin
                    // Release SDA, sample ACK on high phase
                    if (scl_int) begin
                        sda_o <= 1'b1; // release
                        // Sample ACK (slave pulls low for ACK)
                        rx_ack_bit <= sda_i; // 0 = ACK, 1 = NACK
                    end
                end
                M_RX_BIT: begin
                    // Release SDA, sample incoming bit on high phase
                    if (scl_int) begin
                        // sample data
                        shift_reg[7-bit_cnt] <= sda_i;
                    end else begin
                        // low phase – keep SDA released
                        sda_o <= 1'b1;
                    end
                    if (scl_tick && scl_int) begin
                        if (bit_cnt < 3'd7) begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
                M_RX_ACK: begin
                    // Send ACK/NACK depending on CR.ACK (0 = ACK, 1 = NACK)
                    if (!scl_int) begin
                        // low phase – drive ACK/NACK
                        sda_o <= cr_latched.ACK ? 1'b1 : 1'b0;
                    end else begin
                        // high phase – release
                        sda_o <= 1'b1;
                    end
                end
                M_STOP: begin
                    // Generate STOP: SDA goes high while SCL high
                    if (scl_int) begin
                        sda_o <= 1'b1; // release – STOP edge
                    end else begin
                        // Ensure SDA was low before rising edge
                        sda_o <= 1'b0; // keep low during low phase
                    end
                end
                M_DONE: begin
                    // Capture received byte
                    if (cr_latched.RD) begin
                        rxr <= shift_reg;
                    end
                    // Update status bits
                    sr[7]   <= rx_ack_bit;          // RxACK (0 = ACKed)
                    sr[6]   <= (mstate == M_IDLE) ? 1'b0 : 1'b1; // BUSY
                    sr[5]   <= arb_lost;            // AL (arbitration lost)
                    sr[1]   <= 1'b0;                // TIP cleared when done
                    sr[0]   <= (arb_lost) ? 1'b1 : sr[0]; // set IF on completion or arbitration loss
                    // Release lines
                    sda_o   <= 1'b1;
                end
                default: ;
            endcase

            // Arbitration lost handling – abort current command
            if (arb_lost) begin
                cmd_active <= 1'b0;
                sr[5]      <= 1'b1;   // set AL
                sr[0]      <= 1'b1;   // set IF
                mstate     <= M_IDLE;
            end
        end
    end

    // --------------------------------------------------------------------
    // Status register bits not explicitly assigned elsewhere
    // --------------------------------------------------------------------
    // TIP – transfer in progress
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[1] <= 1'b0;
        end else begin
            sr[1] <= cmd_active;
        end
    end

    // BUSY – reflects bus activity (START until STOP)
    // Simplified: set when any command with STA is active, cleared on STOP
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[6] <= 1'b0;
        end else begin
            if (cr_latched.STA && cmd_start)
                sr[6] <= 1'b1;
            else if (cr_latched.STO && mstate == M_STOP)
                sr[6] <= 1'b0;
        end
    end

    // Interrupt output
    always_ff @(posedge clk) begin
        if (rst) begin
            inta_o <= 1'b0;
        end else begin
            inta_o <= sr[0] && ctr[6]; // IF && IEN
        end
    end

endmodule
