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
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
    // ------------------------------------------------------------
    // 1. Synchronise and debounce the asynchronous inputs (ignore ≤4‑clk glitches)
    // ------------------------------------------------------------
    // ---- synchroniser -------------------------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync_0 <= 1'b1;
            scl_sync_1 <= 1'b1;
            sda_sync_0 <= 1'b1;
            sda_sync_1 <= 1'b1;
        end else begin
            scl_sync_0 <= scl;
            scl_sync_1 <= scl_sync_0;
            sda_sync_0 <= sda_i;
            sda_sync_1 <= sda_sync_0;
        end
    end

    // ---- debounce (ignore pulses ≤4 cycles) ---------------------------
    logic scl_filt, sda_filt;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            scl_cnt  <= 3'd0;
        end else begin
            if (scl_sync_1 != scl_filt) begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) begin
                    scl_filt <= scl_sync_1;
                    scl_cnt  <= 3'd0;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b1;
            sda_cnt  <= 3'd0;
        end else begin
            if (sda_sync_1 != sda_filt) begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) begin
                    sda_filt <= sda_sync_1;
                    sda_cnt  <= 3'd0;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection on the filtered signals
    // ------------------------------------------------------------
    logic scl_prev, sda_prev;
    logic scl_rise, scl_fall, sda_rise, sda_fall;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_filt;
            sda_prev <= sda_filt;
        end
    end

    assign scl_rise =  scl_filt && !scl_prev;
    assign scl_fall = !scl_filt &&  scl_prev;
    assign sda_rise =  sda_filt && !sda_prev;
    assign sda_fall = !sda_filt &&  sda_prev;

    // ------------------------------------------------------------
    // 3. START / STOP detection
    // ------------------------------------------------------------
    logic start_cond, stop_cond;
    assign start_cond = scl_filt && sda_fall;   // falling SDA while SCL = 1
    assign stop_cond  = scl_filt && sda_rise;   // rising  SDA while SCL = 1

    // ------------------------------------------------------------
    // 4. Internal registers and state machine
    // ------------------------------------------------------------
    // internal RW registers
    logic [7:0] reg0_int, reg1_int, reg2_int, reg3_int;
    // register pointer
    logic [7:0] ptr_reg;
    // shift registers for incoming/outgoing bytes
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;
    // bit counter (0 … 7)
    logic [2:0] bit_cnt;

    // direction flag from address byte (0 = master write, 1 = master read)
    logic dir_master_read;

    // address match flag (device address 0x3C)
    logic address_match;

    // flag that an ACK phase has been completed (used to know when to leave ACK state)
    logic ack_phase_done;

    // ----------------------------------------------------------------
    // State machine definition
    // ----------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,               // receiving address byte
        ST_ACK_ADDR,          // ACK/NACK address
        ST_RX_PTR,            // receiving register pointer byte (write)
        ST_ACK_PTR,           // ACK after pointer
        ST_RX_DATA,           // receiving data byte (write)
        ST_ACK_DATA,          // ACK after data byte
        ST_TX_DATA,           // transmitting data byte (read)
        ST_MASTER_ACK,        // master ACK/NACK after transmitted byte
        ST_IGNORE              // ignore bus until next START
    } state_t;

    state_t state, next_state;

    // ----------------------------------------------------------------
    // Helper: read register value based on pointer
    // ----------------------------------------------------------------
    function automatic logic [7:0] read_register (input logic [7:0] p);
        case (p)
            8'd0:   read_register = reg0_int;
            8'd1:   read_register = reg1_int;
            8'd2:   read_register = reg2_int;
            8'd3:   read_register = reg3_int;
            8'd4:   read_register = reg4_i;
            8'd5:   read_register = reg5_i;
            8'd6:   read_register = reg6_i;
            8'd7:   read_register = reg7_i;
            default:read_register = 8'h00;
        endcase
    endfunction

    // ----------------------------------------------------------------
    // Sequential logic: state transitions & core registers
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // reset all state & registers
            state           <= ST_IDLE;
            sda_o           <= 1'b1;
            reg0_int        <= 8'd0;
            reg1_int        <= 8'd0;
            reg2_int        <= 8'd0;
            reg3_int        <= 8'd0;
            ptr_reg         <= 8'd0;
            bit_cnt         <= 3'd0;
            rx_shift        <= 8'd0;
            tx_shift        <= 8'd0;
            dir_master_read <= 1'b0;
            ack_phase_done  <= 1'b0;
        end else begin
            // default: stay in current state
            state <= next_state;

            // --------- START condition resets transaction ----------
            if (start_cond) begin
                state        <= ST_ADDR;
                bit_cnt      <= 3'd7;
                rx_shift     <= 8'd0;
                sda_o        <= 1'b1;          // release bus
                ack_phase_done <= 1'b0;
            end

            // ----------------------------------------------------
            // State actions
            // ----------------------------------------------------
            case (state)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                // ------------------------------------------------
                // Receive address byte (8 bits)
                // ------------------------------------------------
                ST_ADDR: begin
                    if (scl_rise) begin
                        rx_shift[bit_cnt] <= sda_filt;
                        if (bit_cnt == 0) begin
                            // address byte received
                            address_match   <= (rx_shift[7:1] == 7'h3C);
                            dir_master_read <= rx_shift[0];
                            next_state       <= ST_ACK_ADDR;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end

                // ------------------------------------------------
                // ACK / NACK address byte
                // ------------------------------------------------
                ST_ACK_ADDR: begin
                    // drive ACK low (if match) while SCL is low
                    if (scl_fall) begin
                        sda_o <= address_match ? 1'b0 : 1'b1;
                        ack_phase_done <= 1'b0; // will be set after we see the rising edge
                    end
                    // after the master sees the ACK (SCL high) we note it
                    if (scl_rise) begin
                        ack_phase_done <= 1'b1;
                    end
                    // on the following falling edge we release the line and move on
                    if (ack_phase_done && scl_fall) begin
                        sda_o <= 1'b1; // release
                        if (address_match) begin
                            if (dir_master_read) begin
                                // prepare first byte to transmit
                                tx_shift <= read_register(ptr_reg);
                                bit_cnt  <= 3'd7;
                                next_state <= ST_TX_DATA;
                            end else begin
                                // master will write pointer next
                                next_state <= ST_RX_PTR;
                                bit_cnt   <= 3'd7;
                                rx_shift  <= 8'd0;
                            end
                        end else begin
                            next_state <= ST_IGNORE;
                        end
                        ack_phase_done <= 1'b0;
                    end
                end

                // ------------------------------------------------
                // Receive register pointer (write direction)
                // ------------------------------------------------
                ST_RX_PTR: begin
                    if (scl_rise) begin
                        rx_shift[bit_cnt] <= sda_filt;
                        if (bit_cnt == 0) begin
                            ptr_reg   <= rx_shift; // store pointer
                            next_state <= ST_ACK_PTR;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end

                // ------------------------------------------------
                // ACK after pointer byte
                // ------------------------------------------------
                ST_ACK_PTR: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;          // ACK
                        ack_phase_done <= 1'b0;
                    end
                    if (scl_rise) begin
                        ack_phase_done <= 1'b1;
                    end
                    if (ack_phase_done && scl_fall) begin
                        sda_o <= 1'b1;          // release
                        // ready for data bytes
                        next_state <= ST_RX_DATA;
                        bit_cnt   <= 3'd7;
                        rx_shift  <= 8'd0;
                        ack_phase_done <= 1'b0;
                    end
                end

                // ------------------------------------------------
                // Receive data byte (write direction)
                // ------------------------------------------------
                ST_RX_DATA: begin
                    if (scl_rise) begin
                        rx_shift[bit_cnt] <= sda_filt;
                        if (bit_cnt == 0) begin
                            // write completed
                            // Update RW registers if address 0‑3
                            case (ptr_reg)
                                8'd0: reg0_int <= rx_shift;
                                8'd1: reg1_int <= rx_shift;
                                8'd2: reg2_int <= rx_shift;
                                8'd3: reg3_int <= rx_shift;
                                default: ; // read‑only registers ignored
                            endcase
                            // increment pointer (wrap automatically)
                            ptr_reg <= ptr_reg + 8'd1;
                            next_state <= ST_ACK_DATA;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end

                // ------------------------------------------------
                // ACK after data byte
                // ------------------------------------------------
                ST_ACK_DATA: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;          // ACK
                        ack_phase_done <= 1'b0;
                    end
                    if (scl_rise) begin
                        ack_phase_done <= 1'b1;
                    end
                    if (ack_phase_done && scl_fall) begin
                        sda_o <= 1'b1;          // release
                        // stay in RX_DATA to accept more bytes
                        next_state <= ST_RX_DATA;
                        bit_cnt   <= 3'd7;
                        rx_shift  <= 8'd0;
                        ack_phase_done <= 1'b0;
                    end
                end

                // ------------------------------------------------
                // Transmit data byte (read direction)
                // ------------------------------------------------
                ST_TX_DATA: begin
                    // drive bits while SCL is low, before the rising edge
                    if (scl_fall) begin
                        sda_o <= tx_shift[bit_cnt];
                    end
                    // after the master has sampled (SCL high), just hold value
                    if (scl_rise) begin
                        // nothing to do
                    end
                    // after the 8th bit has been sent, prepare for master ACK phase
                    if (bit_cnt == 0 && scl_rise) begin
                        next_state <= ST_MASTER_ACK;
                    end
                    // decrement bit counter after each bit has been sent (on falling edge)
                    if (scl_fall && bit_cnt != 0) begin
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end

                // ------------------------------------------------
                // Master ACK/NACK after transmitted byte
                // ------------------------------------------------
                ST_MASTER_ACK: begin
                    // release the line during ACK bit
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                    end
                    // sample master's ACK on the rising edge of SCL
                    if (scl_rise) begin
                        // master drives SDA during this high period
                        // capture it now
                        if (sda_filt == 1'b0) begin
                            // ACK – continue with next byte
                            ptr_reg <= ptr_reg + 8'd1;
                            tx_shift <= read_register(ptr_reg + 8'd1);
                            bit_cnt  <= 3'd7;
                            next_state <= ST_TX_DATA;
                        end else begin
                            // NACK – stop transmitting, wait for next START
                            next_state <= ST_IDLE;
                        end
                    end
                end

                // ------------------------------------------------
                // Ignore everything until next START (address mismatch)
                // ------------------------------------------------
                ST_IGNORE: begin
                    sda_o <= 1'b1; // release bus
                    // stay here; a new START will reset the FSM (handled at top)
                end

                default: begin
                    // safety fallback
                    state <= ST_IDLE;
                end
            endcase
        end
    end

    // ----------------------------------------------------------------
    // Next‑state combinational logic (default stay in current state)
    // ----------------------------------------------------------------
    always_comb begin
        next_state = state; // default
        // (All state changes are driven inside the sequential block above,
        //  therefore this block only provides a default to avoid latches.)
    end

    // ----------------------------------------------------------------
    // Output register assignments
    // ----------------------------------------------------------------
    assign reg0_o = reg0_int;
    assign reg1_o = reg1_int;
    assign reg2_o = reg2_int;
    assign reg3_o = reg3_int;

endmodule
