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
    // Register definitions
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_TX_BYTE,
        S_TX_ACK,
        S_RX_BYTE,
        S_RX_ACK,
        S_STOP,
        S_DONE,
        S_ARB_LOST
    } state_t;

    // registers
    logic [15:0] prer;                     // prescale register
    logic [7:0]  ctr;                      // control register
    logic [7:0]  txr;                      // transmit register
    logic [7:0]  rxr;                      // receive register
    logic [7:0]  cr;                       // command register (latched)
    logic [7:0]  sr;                       // status register (read only)

    // ------------------------------------------------------------
    // Reset values
    // ------------------------------------------------------------
    localparam [15:0] PRER_RST = 16'hFFFF; // 0xFF low + 0xFF high
    localparam [7:0]  CTR_RST  = 8'h00;
    localparam [7:0]  SR_RST   = 8'h00;

    // ------------------------------------------------------------
    // Bus interface (register read/write)
    // ------------------------------------------------------------
    // generate acknowledge (single cycle)
    logic ack_r;
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_r <= 1'b0;
        end else begin
            // generate ACK only when a new transfer is seen
            if (cyc_i && stb_i && !ack_r)
                ack_r <= 1'b1;
            else
                ack_r <= 1'b0;
        end
    end
    assign ack_o = ack_r;

    // read data mux
    always_comb begin
        case (adr_i)
            3'd0:   dat_o = prer[7:0];
            3'd1:   dat_o = prer[15:8];
            3'd2:   dat_o = ctr;
            3'd3:   dat_o = (we_i) ? txr : rxr; // read returns RXR, write goes to TXR
            3'd4:   dat_o = sr;
            default:dat_o = 8'h00;
        endcase
    end

    // write logic (only when write enabled and ack generated)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer <= PRER_RST;
            ctr  <= CTR_RST;
            txr  <= 8'h00;
            cr   <= 8'h00;
            sr   <= SR_RST;
        end else if (cyc_i && stb_i && we_i && ack_r) begin
            case (adr_i)
                3'd0:  prer[7:0]   <= dat_i;
                3'd1:  prer[15:8]  <= dat_i;
                3'd2:  ctr        <= dat_i;
                3'd3:  txr        <= dat_i;
                3'd4:  cr         <= dat_i; // command register
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Control and status bits
    // ------------------------------------------------------------
    // Extract control bits
    logic en, ien;
    assign en  = ctr[7];
    assign ien = ctr[6];

    // Command bits (latched when a command is accepted)
    logic cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack, cmd_iack;
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            cmd_iack <= 1'b0;
        end else if (cyc_i && stb_i && we_i && ack_r && adr_i == 3'd4) begin
            // latch command bits from CR write
            cmd_sta  <= cr[7];
            cmd_sto  <= cr[6];
            cmd_rd   <= cr[5];
            cmd_wr   <= cr[4];
            cmd_ack  <= cr[3];
            cmd_iack <= cr[0];
        end else begin
            // default: no command
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            cmd_iack <= 1'b0;
        end
    end

    // ------------------------------------------------------------
    // I2C Master State Machine
    // ------------------------------------------------------------
    state_t state, next_state;
    logic [3:0] bit_cnt;        // counts bits 7 downto 0
    logic [7:0] shift_reg;      // shift register for TX/RX
    logic       scl_tick;       // high‑phase enable (one P‑cycle)
    logic [15:0] presc_cnt;     // prescale counter
    logic       scl_int;        // internal generated clock (high when 1)
    logic       arb_lost;        // arbitration lost flag
    logic [2:0]  arb_cnt;        // counter for 4‑cycle release after arb loss

    // prescaler counter – generates one internal SCL pulse every (prer+1) cycles
    always_ff @(posedge clk) begin
        if (rst) begin
            presc_cnt <= 16'd0;
            scl_tick  <= 1'b0;
            scl_int   <= 1'b1; // idle high
        end else if (en && state != S_IDLE && state != S_ARB_LOST) begin
            if (presc_cnt == prer) begin
                presc_cnt <= 16'd0;
                scl_tick  <= 1'b1;
                scl_int   <= ~scl_int;
            end else begin
                presc_cnt <= presc_cnt + 16'd1;
                scl_tick  <= 1'b0;
            end
        end else begin
            // when disabled keep line released
            presc_cnt <= 16'd0;
            scl_tick  <= 1'b0;
            scl_int   <= 1'b1;
        end
    end

    // ----------------------------------------------------------------
    // Output drivers for Open‑drain lines
    // ----------------------------------------------------------------
    // SCL driver: pull low during the low phase, release otherwise
    always_comb begin
        if (!en) begin
            scl_o = 1'b1; // released
        end else if (state == S_ARB_LOST) begin
            scl_o = 1'b1; // released during arbitration recovery
        end else if (scl_int == 1'b0) begin
            scl_o = 1'b0; // drive low
        end else begin
            scl_o = 1'b1; // release for high phase
        end
    end

    // SDA driver – depends on state and bit being transmitted
    always_comb begin
        // default: released
        sda_o = 1'b1;

        case (state)
            S_START:   sda_o = 1'b0;               // pull low for start condition
            S_TX_BYTE: sda_o = shift_reg[7];      // drive current data bit (MSB first)
            S_TX_ACK:  sda_o = 1'b1;               // release for ACK from slave
            S_RX_BYTE: sda_o = 1'b1;               // release to sample slave data
            S_RX_ACK:  sda_o = cmd_ack ? 1'b1 : 1'b0; // send ACK/NACK after read
            S_STOP:    sda_o = 1'b1;               // release after stop (handled by timing)
            default:   sda_o = 1'b1;
        endcase
    end

    // ----------------------------------------------------------------
    // Arbitration detection
    // ----------------------------------------------------------------
    // If we release SDA (sending a '1') and the bus is forced low while SCL high,
    // arbitration is lost.
    always_ff @(posedge clk) begin
        if (rst) begin
            arb_lost <= 1'b0;
            arb_cnt  <= 3'd0;
        end else if (state != S_IDLE && state != S_ARB_LOST) begin
            if (scl_i && sda_o && !sda_i) begin
                arb_lost <= 1'b1;
            end
        end else if (state == S_ARB_LOST) begin
            if (arb_cnt == 3'd4) begin
                arb_lost <= 1'b0; // recovery complete
                arb_cnt  <= 3'd0;
            end else begin
                arb_cnt <= arb_cnt + 3'd1;
            end
        end else begin
            arb_lost <= 1'b0;
            arb_cnt  <= 3'd0;
        end
    end

    // ----------------------------------------------------------------
    // State transition logic
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            bit_cnt    <= 4'd0;
            shift_reg  <= 8'd0;
        end else begin
            state <= next_state;

            // shift register handling for TX
            if (state == S_TX_BYTE && scl_tick && scl_int == 1'b0) begin
                // falling edge of SCL – shift next bit
                shift_reg <= {shift_reg[6:0], 1'b0};
                if (bit_cnt != 4'd0) bit_cnt <= bit_cnt - 4'd1;
            end

            // capture received bits during RX
            if (state == S_RX_BYTE && scl_tick && scl_int == 1'b1) begin
                // rising edge of SCL – sample data
                shift_reg <= {shift_reg[6:0], sda_i};
                if (bit_cnt != 4'd0) bit_cnt <= bit_cnt - 4'd1;
            end

            // load shift register for new transmission
            if (state == S_IDLE && (cmd_wr || cmd_rd) && en) begin
                shift_reg <= txr;
                bit_cnt   <= 4'd7;
            end
        end
    end

    // ----------------------------------------------------------------
    // Next‑state combinatorial logic
    // ----------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (arb_lost) begin
                    next_state = S_ARB_LOST;
                end else if (en && (cmd_sta || cmd_wr || cmd_rd || cmd_sto)) begin
                    // start of a command
                    if (cmd_sta) begin
                        next_state = S_START;
                    end else if (cmd_wr) begin
                        next_state = S_TX_BYTE;
                    end else if (cmd_rd) begin
                        next_state = S_RX_BYTE;
                    end else if (cmd_sto) begin
                        next_state = S_STOP;
                    end else begin
                        next_state = S_IDLE;
                    end
                end
            end

            S_START: begin
                // after a full SCL high phase we go to next part
                if (scl_tick && scl_int == 1'b1) begin
                    if (cmd_wr)    next_state = S_TX_BYTE;
                    else if (cmd_rd) next_state = S_RX_BYTE;
                    else if (cmd_sto) next_state = S_STOP;
                    else               next_state = S_DONE;
                end
            end

            S_TX_BYTE: begin
                if (bit_cnt == 4'd0 && scl_tick && scl_int == 1'b1) begin
                    // finished sending 8 bits, move to ACK phase
                    next_state = S_TX_ACK;
                end
            end

            S_TX_ACK: begin
                if (scl_tick && scl_int == 1'b1) begin
                    // sample ACK from slave
                    // RxACK = 0 if slave ACKed (line low), 1 otherwise
                    sr[7] = sda_i; // store in status register RxACK bit
                    next_state = (cmd_sto) ? S_STOP : S_DONE;
                end
            end

            S_RX_BYTE: begin
                if (bit_cnt == 4'd0 && scl_tick && scl_int == 1'b1) begin
                    // byte received, move to master send ACK/NACK
                    next_state = S_RX_ACK;
                end
            end

            S_RX_ACK: begin
                if (scl_tick && scl_int == 1'b1) begin
                    // ACK/NACK sent, store received byte
                    rxr = shift_reg;
                    next_state = (cmd_sto) ? S_STOP : S_DONE;
                end
            end

            S_STOP: begin
                // after a full high phase with SDA released, command ends
                if (scl_tick && scl_int == 1'b1) begin
                    next_state = S_DONE;
                end
            end

            S_DONE: begin
                // return to idle
                next_state = S_IDLE;
            end

            S_ARB_LOST: begin
                // stay here for 4 cycles, then go idle
                if (arb_cnt == 3'd4) begin
                    next_state = S_IDLE;
                end
            end

            default: next_state = S_IDLE;
        endcase
    end

    // ----------------------------------------------------------------
    // Status register bits update
    // ----------------------------------------------------------------
    // TIP – transaction in progress
    always_comb begin
        sr[1] = (state != S_IDLE && state != S_DONE && state != S_ARB_LOST);
    end

    // BUSY – set after a START condition, cleared after STOP
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[6] <= 1'b0; // BUSY
        end else if (state == S_START) begin
            sr[6] <= 1'b1;
        end else if (state == S_STOP) begin
            sr[6] <= 1'b0;
        end
    end

    // AL – arbitration lost
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[5] <= 1'b0;
        end else if (arb_lost) begin
            sr[5] <= 1'b1;
        end else if (cmd_sta) begin
            sr[5] <= 1'b0; // cleared by a STA command
        end
    end

    // IF – interrupt flag (set when command completes or arbitration lost)
    always_ff @(posedge clk) begin
        if (rst) begin
            sr[0] <= 1'b0;
        end else if (state == S_DONE) begin
            sr[0] <= 1'b1;
        end else if (state == S_ARB_LOST) begin
            sr[0] <= 1'b1;
        end else if (cmd_iack) begin
            sr[0] <= 1'b0; // cleared by IACK write
        end
    end

    // RxACK already set in TX_ACK state (bit 7) – keep other bits zero
    // other reserved bits are always zero
    // ------------------------------------------------------------
    // Interrupt output
    // ------------------------------------------------------------
    assign inta_o = sr[0] & ien;

endmodule
