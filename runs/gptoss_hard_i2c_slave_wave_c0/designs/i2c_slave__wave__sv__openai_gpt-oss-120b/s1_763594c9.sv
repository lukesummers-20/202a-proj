module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read‑only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read‑only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read‑only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read‑only over I2C)
);
    // ------------------------------------------------------------
    // 1. Glitch filter (ignore ≤4‑cycle glitches)
    // ------------------------------------------------------------
    logic scl_sync0, scl_sync1, sda_sync0, sda_sync1;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync0 <= 1'b1;
            scl_sync1 <= 1'b1;
            sda_sync0 <= 1'b1;
            sda_sync1 <= 1'b1;
        end else begin
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;
        end
    end

    // filtered versions
    logic scl_filt, sda_filt;
    logic [2:0] scl_cnt, sda_cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            scl_cnt  <= 3'd0;
        end else begin
            if (scl_sync1 == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) begin
                    scl_filt <= scl_sync1;
                    scl_cnt  <= 3'd0;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b1;
            sda_cnt  <= 3'd0;
        end else begin
            if (sda_sync1 == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) begin
                    sda_filt <= sda_sync1;
                    sda_cnt  <= 3'd0;
                end
            end
        end
    end

    // delayed versions for edge / start‑stop detection
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    // edge detection on filtered signals
    logic scl_rising, scl_falling;
    assign scl_rising  =  scl_filt  && !scl_filt_d;
    assign scl_falling = !scl_filt &&  scl_filt_d;

    // START / STOP detection (glitch‑filtered)
    logic start_det, stop_det;
    assign start_det =  scl_filt &&  sda_filt_d && !sda_filt;
    assign stop_det  =  scl_filt && !sda_filt_d &&  sda_filt;

    // ------------------------------------------------------------
    // 2. Registers, pointers and internal data
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,        // receive address byte
        ST_ACK_ADDR,   // ACK/NACK for address
        ST_RX_PTR,     // receive pointer byte (write)
        ST_ACK_PTR,    // ACK after pointer
        ST_RX_DATA,    // receive data byte (write)
        ST_ACK_DATA,   // ACK after data
        ST_TX_BYTE,    // transmit a data byte (read)
        ST_ACK_READ,   // receive master ACK/NACK after transmitted byte
        ST_IGNORE      // ignore traffic for unmatched address
    } state_t;

    state_t state, next_state;

    logic [7:0] shift_reg;        // shift register for receiving
    logic [7:0] recv_byte;       // captured byte after full reception
    logic [7:0] tx_shift;         // byte to be transmitted
    logic [2:0] bit_cnt;         // 7..0 for bits in a byte
    logic [7:0] pointer;         // register pointer (0‑255)
    logic       addr_match;      // does address equal 0x3C ?
    logic       rw_dir;          // direction: 0 = write, 1 = read
    logic       ptr_phase;       // 1 when next received byte is the pointer
    logic [7:0] reg_mem [0:3];    // writable registers 0‑3

    // Output assignments
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // ------------------------------------------------------------
    // 3. Next‑state logic (combinatorial)
    // ------------------------------------------------------------
    always_comb begin
        // default values
        next_state = state;
        case (state)
            ST_IDLE: begin
                if (start_det)               next_state = ST_ADDR;
            end
            ST_ADDR: begin
                if (scl_falling && (bit_cnt == 3'd0))
                    next_state = ST_ACK_ADDR;
            end
            ST_ACK_ADDR: begin
                if (scl_rising) begin
                    if (!addr_match)  next_state = ST_IGNORE;
                    else if (rw_dir)  next_state = ST_TX_BYTE;
                    else              next_state = ST_RX_PTR; // first byte after address is pointer
                end
            end
            ST_RX_PTR: begin
                if (scl_falling && (bit_cnt == 3'd0))
                    next_state = ST_ACK_PTR;
            end
            ST_ACK_PTR: begin
                if (scl_rising)  next_state = ST_RX_DATA;
            end
            ST_RX_DATA: begin
                if (scl_falling && (bit_cnt == 3'd0))
                    next_state = ST_ACK_DATA;
            end
            ST_ACK_DATA: begin
                if (scl_rising)  next_state = ST_RX_DATA; // stay ready for more data
            end
            ST_TX_BYTE: begin
                if (scl_falling && (bit_cnt == 3'd0))
                    next_state = ST_ACK_READ;
            end
            ST_ACK_READ: begin
                if (scl_falling) begin
                    // decision made in sequential block
                    // (stay in ST_ACK_READ until sda sampled)
                end
            end
            ST_IGNORE: begin
                if (start_det)  next_state = ST_ADDR; // repeated start may target us again
            end
            default: next_state = ST_IDLE;
        endcase
        // Global overrides
        if (stop_det) next_state = ST_IDLE;
    end

    // ------------------------------------------------------------
    // 4. Sequential logic (state register, counters, data path)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= ST_IDLE;
            sda_o        <= 1'b1;
            bit_cnt      <= 3'd7;
            shift_reg    <= 8'd0;
            recv_byte    <= 8'd0;
            tx_shift     <= 8'd0;
            pointer      <= 8'd0;
            addr_match   <= 1'b0;
            rw_dir       <= 1'b0;
            ptr_phase    <= 1'b0;
            // initialise writable registers (value undefined after reset – but
            // synthesis tools need a defined reset value; 0 is acceptable)
            reg_mem[0]   <= 8'd0;
            reg_mem[1]   <= 8'd0;
            reg_mem[2]   <= 8'd0;
            reg_mem[3]   <= 8'd0;
        end else begin
            // default release of SDA unless overridden later
            sda_o <= 1'b1;

            // state transition
            state <= next_state;

            // ----------------------------------------------------------------
            // actions common to several states
            // ----------------------------------------------------------------
            // receive bits (address, pointer, data)
            if (state == ST_ADDR || state == ST_RX_PTR || state == ST_RX_DATA) begin
                if (scl_falling) begin
                    shift_reg[bit_cnt] <= sda_filt;
                    if (bit_cnt == 3'd0) begin
                        // full byte captured
                        recv_byte <= shift_reg; // capture before it is overwritten
                        // bit_cnt will be re‑initialised by next state logic
                    end else begin
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end
            end

            // initialise bit counter for new byte reception
            if (state == ST_ADDR) begin
                if (start_det) begin
                    bit_cnt   <= 3'd7;
                    shift_reg <= 8'd0;
                end
                if (next_state == ST_ACK_ADDR) begin
                    // after final bit captured, evaluate address
                    addr_match <= (shift_reg[7:1] == 7'b0111100);
                    rw_dir     <= shift_reg[0];
                end
            end

            if (state == ST_RX_PTR) begin
                if (start_det) begin
                    bit_cnt   <= 3'd7;
                    shift_reg <= 8'd0;
                end
                if (next_state == ST_ACK_PTR) begin
                    // recv_byte already holds the pointer value
                end
            end

            if (state == ST_RX_DATA) begin
                if (start_det) begin
                    bit_cnt   <= 3'd7;
                    shift_reg <= 8'd0;
                end
                if (next_state == ST_ACK_DATA) begin
                    // recv_byte already holds data byte
                end
            end

            // ----------------------------------------------------------------
            // ACK handling (drive SDA low for one clock pulse)
            // ----------------------------------------------------------------
            if (state == ST_ACK_ADDR) begin
                sda_o <= addr_match ? 1'b0 : 1'b1; // ACK only if address matches
                // after rising edge we move to next state (handled by next_state logic)
            end
            if (state == ST_ACK_PTR) begin
                sda_o <= 1'b0;                 // always ACK pointer byte
                if (scl_rising) begin
                    pointer   <= recv_byte;     // set pointer
                end
            end
            if (state == ST_ACK_DATA) begin
                sda_o <= 1'b0;                 // ACK data byte
                if (scl_rising) begin
                    // write to RAM if address in 0‑3
                    if (pointer[7:2] == 2'b00) begin // 0‑3
                        reg_mem[pointer[1:0]] <= recv_byte;
                    end
                    // update pointer (wrap automatically)
                    pointer <= pointer + 8'd1;
                end
            end

            // ----------------------------------------------------------------
            // Transmit byte (read direction)
            // ----------------------------------------------------------------
            if (state == ST_TX_BYTE) begin
                if (scl_falling) begin
                    // drive current data bit
                    sda_o <= tx_shift[bit_cnt];
                    if (bit_cnt == 3'd0) begin
                        // last bit will be followed by ACK phase
                    end else begin
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end
                // initialise bit counter when entering this state
                if (next_state != state) begin
                    bit_cnt <= 3'd7;
                end
            end

            // load tx_shift when ready to send a new byte (after address ACK or after master ACK)
            if (state == ST_ACK_ADDR && addr_match && rw_dir && scl_rising) begin
                // first byte of a read transfer
                case (pointer)
                    8'd0: tx_shift <= reg_mem[0];
                    8'd1: tx_shift <= reg_mem[1];
                    8'd2: tx_shift <= reg_mem[2];
                    8'd3: tx_shift <= reg_mem[3];
                    8'd4: tx_shift <= reg4_i;
                    8'd5: tx_shift <= reg5_i;
                    8'd6: tx_shift <= reg6_i;
                    8'd7: tx_shift <= reg7_i;
                    default: tx_shift <= 8'd0;
                endcase
                // bit counter will be set by ST_TX_BYTE entry
            end
            if (state == ST_ACK_READ && scl_falling) begin
                // master drives ACK/NACK during this 9th clock
                if (sda_filt == 1'b0) begin
                    // ACK – continue reading next byte
                    pointer <= pointer + 8'd1;
                    case (pointer + 8'd1)
                        8'd0: tx_shift <= reg_mem[0];
                        8'd1: tx_shift <= reg_mem[1];
                        8'd2: tx_shift <= reg_mem[2];
                        8'd3: tx_shift <= reg_mem[3];
                        8'd4: tx_shift <= reg4_i;
                        8'd5: tx_shift <= reg5_i;
                        8'd6: tx_shift <= reg6_i;
                        8'd7: tx_shift <= reg7_i;
                        default: tx_shift <= 8'd0;
                    endcase
                    // prepare to send next byte
                    bit_cnt   <= 3'd7;
                    // stay in TX state on next cycle
                    // (next_state logic will move from ACK_READ to TX_BYTE after ACK)
                end else begin
                    // NACK – end of read transaction
                    // wait for STOP; remain idle after STOP detection
                end
            end

            // ----------------------------------------------------------------
            // Global handling of START / STOP (reset transaction)
            // ----------------------------------------------------------------
            if (start_det) begin
                // a START (including repeated START) aborts current byte and
                // begins a fresh address phase
                bit_cnt    <= 3'd7;
                shift_reg  <= 8'd0;
                recv_byte  <= 8'd0;
                ptr_phase  <= 1'b0;
            end
            if (stop_det) begin
                // release SDA and return to idle
                sda_o   <= 1'b1;
                // pointer, registers retain current values (no change)
            end
        end
    end
endmodule
