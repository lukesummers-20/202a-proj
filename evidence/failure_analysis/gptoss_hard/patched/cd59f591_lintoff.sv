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
    //======================================================================
    // Register file
    //======================================================================
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register (read‑only)
    logic [7:0]  cr;            // command register (write‑only)
    logic [7:0]  sr;            // status register (read‑only)

    // Reset values
    localparam [15:0] PRER_RESET = 16'hFFFF;
    localparam [7:0]  CTR_RESET  = 8'h00;
    localparam [7:0]  SR_RESET   = 8'h00;

    //======================================================================
    // Host side bus handling (single‑cycle ACK)
    //======================================================================
    logic ack_pending;

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o       <= 1'b0;
            ack_pending <= 1'b0;
            dat_o       <= 8'h00;
        end else begin
            // generate a one‑cycle acknowledge
            if (cyc_i && stb_i && !ack_o) begin
                ack_o       <= 1'b1;
                ack_pending <= 1'b1;
                // read data on ack cycle
                case (adr_i)
                    3'd0:   dat_o <= prer[7:0];
                    3'd1:   dat_o <= prer[15:8];
                    3'd2:   dat_o <= ctr;
                    3'd3:   dat_o <= rxr;
                    3'd4:   dat_o <= sr;
                    default:dat_o <= 8'h00;
                endcase
            end else begin
                ack_o       <= 1'b0;
                ack_pending <= 1'b0;
            end
        end
    end

    //======================================================================
    // Register read/write logic
    //======================================================================
    // Command latched fields
    logic cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack, cmd_iack;
    logic cmd_pending;
    // Command registers (latched on write)
    always_ff @(posedge clk) begin
        if (rst) begin
            prer          <= PRER_RESET;
            ctr           <= CTR_RESET;
            txr           <= 8'h00;
            cr            <= 8'h00;
            cmd_pending   <= 1'b0;
            cmd_sta       <= 1'b0;
            cmd_sto       <= 1'b0;
            cmd_rd        <= 1'b0;
            cmd_wr        <= 1'b0;
            cmd_ack       <= 1'b0;
            cmd_iack      <= 1'b0;
        end else begin
            if (cyc_i && stb_i && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;                 // PRER low byte
                    3'd1: prer[15:8] <= dat_i;                 // PRER high byte
                    3'd2: ctr        <= dat_i & 8'hC0;          // only EN(7) and IEN(6) are writable
                    3'd3: txr        <= dat_i;                 // TXR
                    3'd4: begin                               // CR
                            cr <= dat_i;
                            // IACK handling (bit 0)
                            cmd_iack <= dat_i[0];
                            if (dat_i[0])
                                sr[0] <= 1'b0;               // clear IF
                            // latch command bits (bits 7..4, 3)
                            cmd_sta  <= dat_i[7];
                            cmd_sto  <= dat_i[6];
                            cmd_rd   <= dat_i[5];
                            cmd_wr   <= dat_i[4];
                            cmd_ack  <= dat_i[3];
                            // command start condition (ignore if EN == 0)
                            if (ctr[7]) begin
                                // any command bits other than IACK trigger a pending command
                                if (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])
                                    cmd_pending <= 1'b1;
                            end
                         end
                    default: ; // 5‑7 unused
                endcase
            end
        end
    end

    //======================================================================
    // I2C operation state machine
    //======================================================================
    typedef enum logic [3:0] {
        S_IDLE,
        S_START_LOW,   // SDA low while SCL high (start condition)
        S_START_HIGH, // pull SCL low after start
        S_BIT_LOW,     // drive/release SDA while SCL low
        S_BIT_HIGH,    // SCL high phase, sample or check arbitration
        S_ACK_LOW,     // 9th clock low phase
        S_ACK_HIGH,    // 9th clock high phase, capture ACK
        S_STOP_LOW,    // both lines low before stop
        S_STOP_HIGH    // generate stop (SCL high then SDA high)
    } i2c_state_t;

    i2c_state_t state, next_state;
    logic [15:0] p_val;                 // prescaler + 1
    logic [$clog2(65536)-1:0] timer;  // generic timer
    logic [2:0] bitcnt;                // 0‑7 bit counter
    logic arbitration_lost;            // flag set when arbitration lost

    // previous bus samples – used for stop detection and edge detection
    logic prev_sda_i, prev_scl_i;
    always_ff @(posedge clk) begin
        if (rst) begin
            prev_sda_i <= 1'b1;
            prev_scl_i <= 1'b1;
        end else begin
            prev_sda_i <= sda_i;
            prev_scl_i <= scl_i;
        end
    end

    // combinational next‑state logic
    always_comb begin
        // default keep current outputs
        next_state = state;
        // default timer hold
        // timer update is performed in sequential block
        case (state)
            S_IDLE: begin
                if (cmd_pending && !arbitration_lost) begin
                    next_state = (cmd_sta) ? S_START_LOW : S_BIT_LOW;
                end
            end
            S_START_LOW: begin
                // after holding start low for P cycles go to pulling SCL low
                if (timer == 0)
                    next_state = S_START_HIGH;
            end
            S_START_HIGH: begin
                if (timer == 0) begin
                    // after start, decide next operation
                    if (cmd_wr || cmd_rd)
                        next_state = S_BIT_LOW;
                    else if (cmd_sto)
                        next_state = S_STOP_LOW;
                    else
                        next_state = S_IDLE;
                end
            end
            S_BIT_LOW: begin
                if (timer == 0)
                    next_state = S_BIT_HIGH;
            end
            S_BIT_HIGH: begin
                if (timer == 0)
                    next_state = (bitcnt == 0) ? S_ACK_LOW : S_BIT_LOW;
            end
            S_ACK_LOW: begin
                if (timer == 0)
                    next_state = S_ACK_HIGH;
            end
            S_ACK_HIGH: begin
                if (timer == 0) begin
                    if (cmd_sto)
                        next_state = S_STOP_LOW;
                    else
                        next_state = S_IDLE;
                end
            end
            S_STOP_LOW: begin
                if (timer == 0)
                    next_state = S_STOP_HIGH;
            end
            S_STOP_HIGH: begin
                if (timer == 0)
                    next_state = S_IDLE;
            end
        endcase
    end

    // Sequential state machine, timer handling, and I/O control
    always_ff @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            timer            <= 0;
            p_val            <= 16'd0;
            bitcnt           <= 3'd0;
            sda_o            <= 1'b1;
            scl_o            <= 1'b1;
            rxr              <= 8'h00;
            sr               <= SR_RESET;
            arbitration_lost <= 1'b0;
        end else begin
            // compute prescaler + 1 (minimum 3 per spec)
            p_val <= prer + 16'd1;

            // default line drivers (released)
            sda_o <= 1'b1;
            scl_o <= 1'b1;

            // timer reload when entering a new state
            if (state != next_state) begin
                timer <= p_val;
                // special handling for bit counter reload
                if (next_state == S_BIT_LOW) begin
                    bitcnt <= 3'd7;      // start with MSB
                end
                // start condition: ensure bus idle before start
                if (next_state == S_START_LOW) begin
                    // keep lines released before pulling SDA low
                    sda_o <= 1'b0; // start condition: SDA low while SCL high
                    scl_o <= 1'b1;
                end
            end else begin
                // count down timer (only when >0)
                if (timer != 0)
                    timer <= timer - 1'b1;
            end

            // state actions
            case (state)
                S_IDLE: begin
                    // maintain bus released
                    sda_o <= 1'b1;
                    scl_o <= 1'b1;
                    // clear TIP when idle and no pending command
                    if (!cmd_pending) begin
                        sr[1] <= 1'b0; // TIP
                    end
                end
                S_START_LOW: begin
                    // SDA already forced low, keep SCL released (high)
                    sda_o <= 1'b0;
                    scl_o <= 1'b1;
                end
                S_START_HIGH: begin
                    // Pull SCL low to start clocking
                    sda_o <= 1'b0;
                    scl_o <= 1'b0;
                end
                S_BIT_LOW: begin
                    // Drive or release SDA while SCL is low
                    if (cmd_wr) begin
                        // transmit bit
                        sda_o <= txr[bitcnt];
                    end else begin
                        // receive: release line
                        sda_o <= 1'b1;
                    end
                    scl_o <= 1'b0;
                end
                S_BIT_HIGH: begin
                    // Release SCL to let it go high, wait for possible stretch
                    scl_o <= 1'b1;
                    // if SCL not yet high (stretch), hold timer
                    if (scl_i == 1'b0) begin
                        timer <= timer; // hold
                    end else begin
                        // during high phase, sample or check arbitration
                        if (timer == 0) begin
                            if (cmd_wr) begin
                                // arbitration check when we sent a '1'
                                if (txr[bitcnt] && (sda_i == 1'b0)) begin
                                    arbitration_lost <= 1'b1;
                                    sr[5] <= 1'b1; // AL
                                    sr[0] <= 1'b1; // IF
                                    sr[6] <= 1'b0; // BUSY cleared
                                    sda_o <= 1'b1;
                                    scl_o <= 1'b1;
                                    next_state <= S_IDLE;
                                end
                            end else begin
                                // receive data bit
                                rxr[bitcnt] <= sda_i;
                            end
                            // decrement bit counter if not last bit
                            if (bitcnt != 0) begin
                                bitcnt <= bitcnt - 1'b1;
                            end
                        end
                    end
                end
                S_ACK_LOW: begin
                    // 9th clock low phase
                    scl_o <= 1'b0;
                    // SDA already set according to mode
                    if (cmd_wr) begin
                        // release SDA to capture ACK from slave
                        sda_o <= 1'b1;
                    end else begin
                        // send ACK/NACK after read
                        sda_o <= cmd_ack ? 1'b1 : 1'b0; // ACK=0 (pull low), NACK=1 (release)
                    end
                end
                S_ACK_HIGH: begin
                    // 9th clock high phase – capture ACK for write
                    scl_o <= 1'b1;
                    if (scl_i == 1'b0) begin
                        timer <= timer; // hold during stretch
                    end else if (timer == 0) begin
                        if (cmd_wr) begin
                            sr[7] <= sda_i; // RxACK (0 = ACK from slave)
                        end
                        // command finished; TIP cleared unless STO remains
                        sr[1] <= (cmd_sto) ? 1'b1 : 1'b0;
                    end
                end
                S_STOP_LOW: begin
                    // Both lines low before stop
                    sda_o <= 1'b0;
                    scl_o <= 1'b0;
                end
                S_STOP_HIGH: begin
                    // Release SCL first
                    scl_o <= 1'b1;
                    if (scl_i == 1'b0) begin
                        timer <= timer; // wait for stretch
                    end else if (timer == 0) begin
                        // Finally release SDA – STOP condition
                        sda_o <= 1'b1;
                        // command termination
                        sr[1] <= 1'b0; // TIP cleared
                        sr[0] <= 1'b1; // IF set
                        sr[6] <= 1'b0; // BUSY cleared
                    end
                end
            endcase

            // detect unexpected STOP (arbitration loss) – STOP while we are not generating it
            if (!arbitration_lost && (state != S_IDLE) && (state != S_STOP_HIGH) && (state != S_STOP_LOW)) begin
                if (prev_scl_i && scl_i && !prev_sda_i && sda_i) begin
                    // STOP condition observed on bus while we did not request it
                    arbitration_lost <= 1'b1;
                    sr[5] <= 1'b1; // AL
                    sr[0] <= 1'b1; // IF
                    sr[6] <= 1'b0; // BUSY cleared
                    next_state <= S_IDLE;
                end
            end

            // Update state
            state <= next_state;

        end
    end

    //======================================================================
    // Status register fields
    //======================================================================
    // RxACK (bit7) already updated during ACK_HIGH
    // BUSY (bit6) set when a START has been generated and cleared on STOP
    // AL   (bit5) set on arbitration loss, cleared by next STA command
    // TIP  (bit1) set while a command with RD/WR is active
    // IF   (bit0) set on command completion or arbitration loss, cleared by IACK

    //======================================================================
    // Interrupt output
    //======================================================================
    always_ff @(posedge clk) begin
        if (rst)
            inta_o <= 1'b0;
        else
            inta_o <= (sr[0] && ctr[6]); // IF && IEN
    end

endmodule
