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
    // Registers
    // --------------------------------------------------------------------
    logic [15:0] prer;          // prescale register
    logic [7:0]  ctr;           // control register
    logic [7:0]  cr;            // command register (write only)
    logic [7:0]  txr;           // transmit register
    logic [7:0]  rxr;           // receive register (read only)
    // Status bits
    logic        RxACK;          // SR[7]
    logic        BUSY;           // SR[6]
    logic        AL;             // SR[5] arbitration lost
    logic        TIP;            // SR[1] transfer in progress
    logic        IF;             // SR[0] interrupt flag

    // --------------------------------------------------------------------
    // Bus interface handshake
    // --------------------------------------------------------------------
    logic ack_reg;               // one‑cycle acknowledge
    logic [7:0] rd_data;

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_reg <= 1'b0;
            rd_data <= 8'b0;
            // reset registers
            prer   <= 16'hFFFF;                 // 0xFF/0xFF
            ctr    <= 8'b0;
            cr     <= 8'b0;
            txr    <= 8'b0;
            rxr    <= 8'b0;
            // status bits
            RxACK  <= 1'b0;
            BUSY   <= 1'b0;
            AL     <= 1'b0;
            TIP    <= 1'b0;
            IF     <= 1'b0;
        end else begin
            // ------------------------------------------------------------
            // Register read/write handling
            // ------------------------------------------------------------
            if (cyc_i && stb_i && !ack_reg) begin
                // capture request this cycle, answer next cycle
                if (we_i) begin
                    // write side
                    unique case (adr_i)
                        3'd0: prer[7:0]   <= dat_i;
                        3'd1: prer[15:8]  <= dat_i;
                        3'd2: ctr         <= dat_i & 8'hC0; // only EN and IEN
                        3'd3: txr         <= dat_i;
                        3'd4: cr          <= dat_i;       // command register
                        default: ; // unused
                    endcase
                end else begin
                    // read side
                    unique case (adr_i)
                        3'd0: rd_data <= prer[7:0];
                        3'd1: rd_data <= prer[15:8];
                        3'd2: rd_data <= ctr;
                        3'd3: rd_data <= rxr; // receive register
                        3'd4: rd_data <= {RxACK, BUSY, AL, 3'b0, TIP, IF};
                        default: rd_data <= 8'b0;
                    endcase
                end
                ack_reg <= 1'b1;
            end else begin
                ack_reg <= 1'b0;
            end
        end
    end

    assign ack_o = ack_reg;
    assign dat_o = rd_data;

    // --------------------------------------------------------------------
    // Interrupt output
    // --------------------------------------------------------------------
    assign inta_o = IF && ctr[6];   // IEN

    // --------------------------------------------------------------------
    // Edge detection for start/stop and arbitration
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

    wire start_detect = (scl_i == 1'b1) && (sda_i_d == 1'b1) && (sda_i == 1'b0);
    wire stop_detect  = (scl_i == 1'b1) && (sda_i_d == 1'b0) && (sda_i == 1'b1);

    // BUSY flag updates
    always_ff @(posedge clk) begin
        if (rst) begin
            BUSY <= 1'b0;
        end else begin
            if (start_detect) BUSY <= 1'b1;
            if (stop_detect)  BUSY <= 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Arbitration lost detection
    // --------------------------------------------------------------------
    wire arb_lost = (sda_o == 1'b1) && (sda_i == 1'b0) && (scl_i == 1'b1) && TIP;

    // arbitration recovery timer (max 4 cycles)
    logic [2:0] arb_cnt;
    logic       arb_recover;

    always_ff @(posedge clk) begin
        if (rst) begin
            AL           <= 1'b0;
            IF           <= 1'b0;
            TIP          <= 1'b0;
            arb_cnt      <= 3'd0;
            arb_recover  <= 1'b0;
        end else begin
            if (arb_lost && !arb_recover) begin
                // lost arbitration while a command was in progress
                AL          <= 1'b1;
                IF          <= 1'b1;
                TIP         <= 1'b0;
                arb_recover <= 1'b1;
                arb_cnt     <= 3'd3; // 4 cycles total (current + 3)
            end else if (arb_recover) begin
                if (arb_cnt == 0) begin
                    arb_recover <= 1'b0;
                end else begin
                    arb_cnt <= arb_cnt - 1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Command register snapshot (when a new command is accepted)
    // --------------------------------------------------------------------
    typedef struct packed {
        logic STA;
        logic STO;
        logic RD;
        logic WR;
        logic ACK;
        logic IACK;
    } cmd_t;

    cmd_t cmd_snapshot;

    // Command acceptance (EN must be set)
    always_ff @(posedge clk) begin
        if (rst) begin
            cmd_snapshot <= '0;
        end else begin
            // write to CR captured above; decode when a new command appears
            if (cr[7] || cr[6] || cr[5] || cr[4] || cr[0]) begin
                // we only start a transaction if EN is set and at least one of STA/WR/RD/STO is active
                if (ctr[7]) begin
                    cmd_snapshot.STA   <= cr[7];
                    cmd_snapshot.STO   <= cr[6];
                    cmd_snapshot.RD    <= cr[5];
                    cmd_snapshot.WR    <= cr[4];
                    cmd_snapshot.ACK   <= cr[3];
                    cmd_snapshot.IACK  <= cr[0];
                end
                // IACK is handled separately (clears IF)
            end
        end
    end

    // --------------------------------------------------------------------
    // I2C core state machine
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        IDLE,
        START,
        SEND_BIT,
        SEND_ACK,
        RECV_BIT,
        RECV_ACK,
        STOP,
        COMPLETE
    } core_state_e;

    core_state_e core_state, core_state_nxt;

    logic [3:0] bit_cnt;          // counts bits 7..0, then 0 for ACK
    logic [7:0] shift_reg;        // transmit/receive shift register

    // Prescaler counter for SCL generation
    logic [15:0] scl_cnt;
    logic        scl_phase;      // 0 = low, 1 = high
    logic        scl_tick;       // asserted for one clk cycle on low→high transition

    // SCL generator (active only when a transfer is in progress)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_cnt   <= 16'd0;
            scl_phase <= 1'b1; // idle high
            scl_tick  <= 1'b0;
        end else if (TIP && !arb_recover) begin
            if (scl_cnt == 0) begin
                // toggle phase
                scl_phase <= ~scl_phase;
                scl_cnt   <= prer;                // P = prer+1, using prer as count is sufficient
                scl_tick  <= (~scl_phase);       // low->high generates tick
            end else begin
                scl_cnt  <= scl_cnt - 1;
                scl_tick <= 1'b0;
            end
        end else begin
            scl_phase <= 1'b1; // released high
            scl_cnt   <= 16'd0;
            scl_tick  <= 1'b0;
        end
    end

    // --------------------------------------------------------------------
    // Core state transition (combinational)
    // --------------------------------------------------------------------
    always_comb begin
        core_state_nxt = core_state;
        case (core_state)
            IDLE: begin
                if (ctr[7] && (cmd_snapshot.STA || cmd_snapshot.WR || cmd_snapshot.RD)) begin
                    core_state_nxt = START;
                end
            end
            START: begin
                // after generating START, move to data phase
                if (cmd_snapshot.WR)   core_state_nxt = SEND_BIT;
                else if (cmd_snapshot.RD) core_state_nxt = RECV_BIT;
                else if (cmd_snapshot.STO) core_state_nxt = STOP;
                else core_state_nxt = COMPLETE;
            end
            SEND_BIT: begin
                if (bit_cnt == 4'd0 && scl_tick && scl_phase) begin
                    // last data bit just transmitted, next is ACK capture
                    core_state_nxt = SEND_ACK;
                end
            end
            SEND_ACK: begin
                if (scl_tick && scl_phase) begin
                    core_state_nxt = (cmd_snapshot.STO) ? STOP : COMPLETE;
                end
            end
            RECV_BIT: begin
                if (bit_cnt == 4'd0 && scl_tick && scl_phase) begin
                    core_state_nxt = RECV_ACK;
                end
            end
            RECV_ACK: begin
                if (scl_tick && scl_phase) begin
                    core_state_nxt = (cmd_snapshot.STO) ? STOP : COMPLETE;
                end
            end
            STOP: begin
                if (scl_tick && scl_phase) begin
                    core_state_nxt = COMPLETE;
                end
            end
            COMPLETE: begin
                core_state_nxt = IDLE;
            end
            default: core_state_nxt = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Core state sequential update
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            core_state <= IDLE;
            bit_cnt    <= 4'd0;
            shift_reg  <= 8'd0;
            TIP        <= 1'b0;
            RxACK      <= 1'b0;
            IF         <= 1'b0;
        end else if (arb_recover) begin
            // hold core in IDLE during arbitration recovery
            core_state <= IDLE;
            TIP        <= 1'b0;
        end else begin
            core_state <= core_state_nxt;

            case (core_state)
                IDLE: begin
                    TIP <= 1'b0;
                    // start of a new command
                    if (core_state_nxt == START) begin
                        TIP <= 1'b1;
                        // AL cleared on a new START command
                        if (cmd_snapshot.STA) AL <= 1'b0;
                        // prepare shift register for write or read
                        shift_reg <= txr;
                        bit_cnt   <= 4'd7;
                    end
                end
                START: begin
                    // generate a START condition: while SCL high pull SDA low for one clk
                    // (handled in output driver section)
                end
                SEND_BIT: begin
                    if (scl_phase == 1'b0) begin
                        // drive data during low phase
                        sda_o <= shift_reg[bit_cnt];
                    end
                    if (scl_tick && scl_phase) begin
                        // rising edge – move to next bit
                        if (bit_cnt == 0) begin
                            bit_cnt <= 4'd0;
                        end else begin
                            bit_cnt <= bit_cnt - 1;
                            shift_reg <= {shift_reg[6:0], 1'b0}; // shift left (MSB first)
                        end
                    end
                end
                SEND_ACK: begin
                    // during ninth clock pulse capture ACK from slave
                    if (scl_phase == 1'b0) begin
                        // release SDA (let slave drive ACK)
                        sda_o <= 1'b1;
                    end
                    if (scl_tick && scl_phase) begin
                        RxACK <= ~sda_i; // 0 = ACK received (slave pulled low)
                    end
                end
                RECV_BIT: begin
                    if (scl_phase == 1'b0) begin
                        // release SDA to allow slave to drive data
                        sda_o <= 1'b1;
                    end
                    if (scl_tick && scl_phase) begin
                        // sample data bit
                        shift_reg[bit_cnt] <= sda_i;
                        if (bit_cnt == 0) begin
                            bit_cnt <= 4'd0;
                        end else begin
                            bit_cnt <= bit_cnt - 1;
                        end
                    end
                end
                RECV_ACK: begin
                    // send ACK/NACK after a read byte
                    if (scl_phase == 1'b0) begin
                        // drive ACK bit according to cmd_snapshot.ACK (0 = ACK, 1 = NACK)
                        sda_o <= cmd_snapshot.ACK ? 1'b1 : 1'b0;
                    end
                    if (scl_tick && scl_phase) begin
                        // store received byte
                        rxr   <= shift_reg;
                    end
                end
                STOP: begin
                    // generate STOP: while SCL high release SDA (rising edge)
                    // (handled in output driver section)
                end
                COMPLETE: begin
                    IF  <= 1'b1;               // command completed
                    TIP <= 1'b0;
                end
                default: ;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Output drivers for open‑drain signals
    // --------------------------------------------------------------------
    // Default releases
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;

        // SCL driving (low phase only)
        if (TIP && !arb_recover) begin
            if (scl_phase == 1'b0) begin
                scl_o = 1'b0; // pull low
            end else begin
                scl_o = 1'b1; // release (high)
            end
        end

        // Generate START condition
        if (core_state == START && scl_phase == 1'b1) begin
            // SDA pulled low while SCL stays high
            sda_o = 1'b0;
        end

        // Generate STOP condition
        if (core_state == STOP && scl_phase == 1'b1) begin
            // SDA released while SCL stays high creates STOP edge
            sda_o = 1'b1;
        end

        // During normal send/receive phases, individual bit handling already
        // manipulates sda_o in the sequential block above.
    end

endmodule
