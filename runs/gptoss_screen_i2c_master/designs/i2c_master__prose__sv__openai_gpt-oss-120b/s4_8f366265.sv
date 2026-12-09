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
    // --------------------------------------------------------
    //  Register file
    // --------------------------------------------------------
    logic [7:0] prer_low;   // PRER low byte
    logic [7:0] prer_high;  // PRER high byte
    logic [7:0] ctr;        // Control register
    logic [7:0] txr;        // Transmit register
    logic [7:0] rxr;        // Receive register
    logic [7:0] cr;         // Command register (write only)
    logic [7:0] sr;         // Status register (read only)

    // Reset values
    localparam [7:0] PRER_RST = 8'hFF;
    localparam [7:0] CTR_RST  = 8'h00;
    localparam [7:0] SR_RST   = 8'h00;

    // --------------------------------------------------------
    //  Bus interface – ack and data handling
    // --------------------------------------------------------
    // Request detection (host holds cyc_i && stb_i until ack)
    logic request;
    always_ff @(posedge clk) begin
        if (rst) begin
            request <= 1'b0;
        end else if (cyc_i && stb_i) begin
            request <= 1'b1;
        end else begin
            request <= 1'b0;
        end
    end

    // Generate a single-cycle ack
    logic ack_reg;
    always_ff @(posedge clk) begin
        if (rst) ack_reg <= 1'b0;
        else    ack_reg <= request;
    end
    assign ack_o = ack_reg;

    // Read data mux
    always_comb begin
        case (adr_i)
            3'd0: dat_o = prer_low;
            3'd1: dat_o = prer_high;
            3'd2: dat_o = ctr;
            3'd3: dat_o = rxr;
            3'd4: dat_o = sr;
            default: dat_o = 8'h00;
        endcase
    end

    // Write registers on request && we_i
    always_ff @(posedge clk) begin
        if (rst) begin
            prer_low  <= PRER_RST;
            prer_high <= PRER_RST;
            ctr       <= CTR_RST;
            txr       <= 8'h00;
            cr        <= 8'h00;
            sr        <= SR_RST;
        end else if (request && we_i) begin
            case (adr_i)
                3'd0: prer_low  <= dat_i;
                3'd1: prer_high <= dat_i;
                3'd2: ctr       <= dat_i & 8'hC0; // only EN (7) and IEN (6) are writable
                3'd3: txr       <= dat_i;        // write to TXR
                3'd4: begin
                    // Command register handling
                    cr <= dat_i;
                end
                default: ; // unused
            endcase
        end
    end

    // --------------------------------------------------------
    //  Simple interrupt generation
    // --------------------------------------------------------
    logic int_flag;
    always_ff @(posedge clk) begin
        if (rst) int_flag <= 1'b0;
        else if (sr[0]) int_flag <= 1'b1; // IF set in SR
        else if (cr[0]) int_flag <= 1'b0; // IACK clears IF
    end
    assign inta_o = int_flag & ctr[6]; // IEN

    // --------------------------------------------------------
    //  I2C timing – prescale counter (P = PRER + 1)
    // --------------------------------------------------------
    logic [15:0] prescale;      // combined PRER
    logic [15:0] p_cnt;        // counter for timing
    logic        p_tick;       // pulse when counter reaches zero

    // Combine PRER bytes, note that PRER is little‑endian in spec
    assign prescale = {prer_high, prer_low};

    // Counter counts from prescale down to 0 -> tick
    always_ff @(posedge clk) begin
        if (rst) begin
            p_cnt  <= 16'd0;
            p_tick <= 1'b0;
        end else if (ctr[7]) begin                 // EN must be set for operation
            if (p_cnt == 16'd0) begin
                p_cnt  <= prescale;                 // reload (P = PRER+1)
                p_tick <= 1'b1;
            end else begin
                p_cnt  <= p_cnt - 16'd1;
                p_tick <= 1'b0;
            end
        end else begin
            p_cnt  <= 16'd0;
            p_tick <= 1'b0;
        end
    end

    // --------------------------------------------------------
    //  Command state machine
    // --------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_START,
        S_BIT_TX,   // transmit 8 bits
        S_ACK_RX,   // receive ACK after TX
        S_BIT_RX,   // receive 8 bits
        S_ACK_TX,   // send ACK/NACK after RX
        S_STOP,
        S_DONE
    } cmd_state_t;

    cmd_state_t state, next_state;
    logic [3:0] bit_cnt;          // counts 0..7 for data bits
    logic       sda_drv;         // internal driver (0 = pull low, 1 = release)
    logic       scl_drv;         // internal driver (0 = pull low, 1 = release)

    // Transfer in progress flag (TIP)
    logic tip;
    always_ff @(posedge clk) begin
        if (rst) tip <= 1'b0;
        else if (cr[4] && ctr[7]) tip <= 1'b1; // WR initiates TIP
        else if (cr[5] && ctr[7]) tip <= 1'b1; // RD initiates TIP
        else if (state == S_DONE) tip <= 1'b0;
    end

    // BUSY flag (set after START until STOP)
    logic busy;
    always_ff @(posedge clk) begin
        if (rst) busy <= 1'b0;
        else if (state == S_START) busy <= 1'b1;
        else if (state == S_STOP) busy <= 1'b0;
    end

    // RxACK capture (0 = slave ACKed)
    logic rx_ack;
    always_ff @(posedge clk) begin
        if (rst) rx_ack <= 1'b0;
        else if (state == S_ACK_RX && scl_i && p_tick) begin
            // Sample SDA during ACK clock pulse
            rx_ack <= sda_i;
        end
    end

    // --------------------------------------------------------
    //  Next‑state logic
    // --------------------------------------------------------
    always_comb begin
        // default assignments
        next_state = state;
        sda_drv    = 1'b1;   // released
        scl_drv    = 1'b1;   // released

        case (state)
            S_IDLE: begin
                if (cr[7] && ctr[7])          // STA
                    next_state = S_START;
                else if (cr[4] && ctr[7])     // WR
                    next_state = S_BIT_TX;
                else if (cr[5] && ctr[7])     // RD
                    next_state = S_BIT_RX;
                else if (cr[6] && ctr[7])     // STO alone
                    next_state = S_STOP;
            end

            // -------- START -------------------------------------------------
            S_START: begin
                // Both lines high (released) before START – guarantee by idle state
                // Pull SDA low while SCL is high
                sda_drv = 1'b0; // pull low
                scl_drv = 1'b1; // keep released (high)
                if (p_tick) begin
                    // After at least P cycles, move to next part of command
                    if (cr[4])               // WR next
                        next_state = S_BIT_TX;
                    else if (cr[5])          // RD next
                        next_state = S_BIT_RX;
                    else if (cr[6])          // STO only
                        next_state = S_STOP;
                    else
                        next_state = S_DONE;
                end
            end

            // -------- TRANSMIT 8 data bits ------------------------------------
            S_BIT_TX: begin
                // We drive SDA during low phase, sample ACK on high phase later
                if (p_tick) begin
                    // Toggle SCL phase every tick; we use low phase to drive data
                    // Determine whether we are in low or high phase by parity of bit_cnt
                    // Simplify: drive SDA low for '0', release for '1' during low phase
                    // Here we assume each tick is a full clock period (low+high)
                    // -> we drive each bit for one tick, then advance
                    sda_drv = txr[7-bit_cnt] ? 1'b1 : 1'b0;
                    scl_drv = 1'b0; // pull clock low for the bit
                end else begin
                    scl_drv = 1'b1; // release clock (high)
                end

                if (p_tick && bit_cnt == 4'd7) begin
                    next_state = S_ACK_RX; // after 8th bit
                end
            end

            // -------- RECEIVE ACK after TX ------------------------------------
            S_ACK_RX: begin
                // Release SDA (let slave drive ACK), generate clock pulse
                sda_drv = 1'b1; // release
                scl_drv = 1'b0; // pull low to start ACK clock
                if (p_tick) begin
                    scl_drv = 1'b1; // release high – slave drives SDA
                    // Capture ACK in separate always_ff block
                    if (cr[6])           // STO present?
                        next_state = S_STOP;
                    else
                        next_state = S_DONE;
                end
            end

            // -------- RECEIVE 8 data bits ------------------------------------
            S_BIT_RX: begin
                // Release SDA, generate clock pulses, sample SDA on high phase
                sda_drv = 1'b1; // release
                scl_drv = 1'b0; // pull low during low phase
                if (p_tick) begin
                    scl_drv = 1'b1; // release high – sample SDA
                    // Sample SDA into RXR
                    rxr[7-bit_cnt] <= sda_i;
                    if (bit_cnt == 4'd7) begin
                        if (cr[3]) // ACK bit set in command (bit3)
                            next_state = S_ACK_TX; // send ACK/NACK according to command
                        else if (cr[6]) // STO only after read
                            next_state = S_STOP;
                        else
                            next_state = S_DONE;
                    end
                end
            end

            // -------- SEND ACK/NACK after read --------------------------------
            S_ACK_TX: begin
                // According to command bit 3 (ACK) : 0 -> ACK (pull low), 1 -> NACK (release)
                sda_drv = cr[3] ? 1'b1 : 1'b0;
                scl_drv = 1'b0; // start clock low
                if (p_tick) begin
                    scl_drv = 1'b1; // release high for ACK/NACK bit
                    if (cr[6]) // STO after ACK?
                        next_state = S_STOP;
                    else
                        next_state = S_DONE;
                end
            end

            // -------- STOP ----------------------------------------------------
            S_STOP: begin
                // Ensure SDA low, then release SDA while SCL high
                sda_drv = 1'b0; // keep low
                scl_drv = 1'b1; // release clock (high)
                if (p_tick) begin
                    sda_drv = 1'b1; // release data -> STOP rising edge
                    next_state = S_DONE;
                end
            end

            // -------- DONE ----------------------------------------------------
            S_DONE: begin
                next_state = S_IDLE;
            end

            default: next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------
    //  State register
    // --------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            bit_cnt <= 4'd0;
        end else begin
            state   <= next_state;
            if (state != next_state) begin
                // reset bit counter when entering a new data‑phase
                if (next_state == S_BIT_TX || next_state == S_BIT_RX)
                    bit_cnt <= 4'd0;
            end else if (p_tick && (state == S_BIT_TX || state == S_BIT_RX)) begin
                bit_cnt <= bit_cnt + 4'd1;
            end
        end
    end

    // --------------------------------------------------------
    //  Drive the open‑drain outputs
    // --------------------------------------------------------
    assign scl_o = scl_drv;
    assign sda_o = sda_drv;

    // --------------------------------------------------------
    //  Update status register SR
    // --------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sr <= SR_RST;
        end else begin
            // RxACK bit (bit7) – reflect last captured ACK (0 = ACK)
            sr[7] <= ~rx_ack;
            // BUSY bit (6)
            sr[6] <= busy;
            // AL arbitration lost (5)
            sr[5] <= (sda_drv == 1'b1 && sda_i == 1'b0 && scl_i); // arbitration detection simplified
            // TIP bit (1)
            sr[1] <= tip;
            // IF bit (0)
            sr[0] <= (state == S_DONE) ? 1'b1 : sr[0]; // set when command finished
            // clear IF when IACK written
            if (cr[0]) sr[0] <= 1'b0;
        end
    end

endmodule
