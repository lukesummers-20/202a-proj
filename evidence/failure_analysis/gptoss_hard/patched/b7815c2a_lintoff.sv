/* verilator lint_off BLKANDNBLK */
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
    // --------------------------------------------------------------------
    //  Debounce / glitch filter for async inputs (ignore ≤4 clk cycles glitches)
    // --------------------------------------------------------------------
    logic scl_f, sda_f;               // filtered versions
    logic [2:0] scl_cnt, sda_cnt;     // counters for stability
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f <= 1'b1;
            sda_f <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            // SCL filter
            if (scl == scl_f) begin
                if (scl_cnt != 3'd7) scl_cnt <= scl_cnt + 1;
            end else begin
                scl_cnt <= 3'd0;
            end
            if (scl_cnt == 3'd5) scl_f <= scl;

            // SDA filter
            if (sda_i == sda_f) begin
                if (sda_cnt != 3'd7) sda_cnt <= sda_cnt + 1;
            end else begin
                sda_cnt <= 3'd0;
            end
            if (sda_cnt == 3'd5) sda_f <= sda_i;
        end
    end

    // Edge detection (single‑cycle pulses)
    logic scl_f_prev, sda_f_prev;
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f_prev <= 1'b1;
            sda_f_prev <= 1'b1;
        end else begin
            scl_f_prev <= scl_f;
            sda_f_prev <= sda_f;
        end
    end
    assign scl_rise =  scl_f && !scl_f_prev;
    assign scl_fall = !scl_f &&  scl_f_prev;
    assign sda_rise =  sda_f && !sda_f_prev;
    assign sda_fall = !sda_f &&  sda_f_prev;

    // START = falling SDA while SCL high, STOP = rising SDA while SCL high
    logic start_cond, stop_cond;
    assign start_cond = scl_f && sda_fall;
    assign stop_cond  = scl_f && sda_rise;

    // --------------------------------------------------------------------
    //  State machine definition
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,
        ST_ACK_ADDR,
        ST_RX_BYTE,      // receive pointer or write data
        ST_TX_BYTE,      // transmit read data
        ST_MASTER_ACK   // after TX byte, wait for master ACK/NACK
    } state_t;

    typedef enum logic [1:0] {
        ACK_IDLE,
        ACK_DRIVE,
        ACK_RELEASE
    } ack_phase_t;

    state_t     state, next_state;
    ack_phase_t  ack_phase, next_ack_phase;

    // Counters / registers
    logic [2:0] bit_cnt;                // counts 7..0 for bits in a byte
    logic [7:0] shift_reg;              // receive shift register
    logic [7:0] tx_shift;               // transmit shift register
    logic [7:0] ptr;                    // register pointer
    logic       addr_match;
    logic       rw_dir;                 // 0 = write, 1 = read
    logic       rx_is_ptr;              // true when next received byte is pointer

    // Data source for transmission
    function automatic logic [7:0] read_from_pointer(input logic [7:0] p);
        case (p)
            8'd0:   read_from_pointer = reg0_o;
            8'd1:   read_from_pointer = reg1_o;
            8'd2:   read_from_pointer = reg2_o;
            8'd3:   read_from_pointer = reg3_o;
            8'd4:   read_from_pointer = reg4_i;
            8'd5:   read_from_pointer = reg5_i;
            8'd6:   read_from_pointer = reg6_i;
            8'd7:   read_from_pointer = reg7_i;
            default: read_from_pointer = 8'h00;
        endcase
    endfunction

    // --------------------------------------------------------------------
    //  Sequential state / data update
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= ST_IDLE;
            ack_phase    <= ACK_IDLE;
            sda_o        <= 1'b1;               // release line
            bit_cnt      <= 3'd0;
            shift_reg    <= 8'd0;
            tx_shift     <= 8'd0;
            ptr          <= 8'd0;
            addr_match   <= 1'b0;
            rw_dir       <= 1'b0;
            rx_is_ptr    <= 1'b0;
            // registers retain X (unspecified)
        end else begin
            // Asynchronous START/STOP have priority
            if (start_cond) begin
                state        <= ST_ADDR;
                ack_phase    <= ACK_IDLE;
                sda_o        <= 1'b1;               // release
                bit_cnt      <= 3'd7;
                shift_reg    <= 8'd0;
                rx_is_ptr    <= 1'b0;
            end else if (stop_cond) begin
                state        <= ST_IDLE;
                ack_phase    <= ACK_IDLE;
                sda_o        <= 1'b1;               // release
            end else begin
                // normal FSM progression
                state     <= next_state;
                ack_phase <= next_ack_phase;

                // Bit counter handling (only when counting)
                if (state == ST_ADDR || state == ST_RX_BYTE) begin
                    if (scl_rise) begin
                        shift_reg <= {shift_reg[6:0], sda_f};
                        if (bit_cnt == 3'd0) begin
                            // byte complete
                            bit_cnt <= 3'd0;
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end else if (state == ST_TX_BYTE) begin
                    if (scl_fall) begin
                        // drive next MSB
                        sda_o <= tx_shift[7];
                    end
                    if (scl_rise) begin
                        // shift left after master samples
                        tx_shift <= {tx_shift[6:0], 1'b0};
                        if (bit_cnt == 3'd0) begin
                            // transmitted last bit
                        end else begin
                            bit_cnt <= bit_cnt - 3'd1;
                        end
                    end
                end else if (state == ST_MASTER_ACK) begin
                    // Release SDA during master's ACK bit
                    if (scl_fall) begin
                        sda_o <= 1'b1;   // release line for ACK
                    end
                end

                // Register write when a data byte has been received
                if (state == ST_RX_BYTE && scl_rise && bit_cnt == 3'd0) begin
                    // shift_reg now holds the received byte
                    if (rx_is_ptr) begin
                        ptr <= shift_reg;
                        rx_is_ptr <= 1'b0;
                    end else begin
                        // write only to registers 0-3
                        case (ptr)
                            8'd0: reg0_o <= shift_reg;
                            8'd1: reg1_o <= shift_reg;
                            8'd2: reg2_o <= shift_reg;
                            8'd3: reg3_o <= shift_reg;
                            default: ; // read‑only registers ignored
                        endcase
                        ptr <= ptr + 8'd1; // wrap automatically
                    end
                end

                // Load transmit byte when entering TX state
                if (state == ST_TX_BYTE && scl_fall && bit_cnt == 3'd7) begin
                    tx_shift <= read_from_pointer(ptr);
                end

                // Increment pointer after master ACK (if ACK received)
                if (state == ST_MASTER_ACK && scl_rise) begin
                    if (sda_f == 1'b0) begin
                        // Master ACKed, move to next byte
                        ptr <= ptr + 8'd1;
                    end
                end
            end
        end
    end

    // --------------------------------------------------------------------
    //  Combinatorial next‑state logic
    // --------------------------------------------------------------------
    always_comb begin
        // defaults
        next_state   = state;
        next_ack_phase = ack_phase;

        case (state)
            ST_IDLE: begin
                // stay idle, sda_o already released
                next_state = ST_IDLE;
            end

            ST_ADDR: begin
                if (scl_rise && bit_cnt == 3'd0) begin
                    // address byte complete
                    addr_match = (shift_reg[7:1] == 7'h3C);
                    rw_dir     = shift_reg[0];
                    next_state = ST_ACK_ADDR;
                    next_ack_phase = ACK_IDLE;
                end
            end

            ST_ACK_ADDR: begin
                // Ack phase handling (two edges of SCL)
                case (ack_phase)
                    ACK_IDLE: begin
                        if (scl_fall) begin
                            // start driving ACK
                            sda_o = addr_match ? 1'b0 : 1'b1;
                            next_ack_phase = ACK_DRIVE;
                        end
                    end
                    ACK_DRIVE: begin
                        if (scl_rise) begin
                            // keep driven during high; nothing extra
                        end
                        if (scl_fall) begin
                            // end of ACK bit, release line
                            sda_o = 1'b1;
                            next_ack_phase = ACK_RELEASE;
                        end
                    end
                    ACK_RELEASE: begin
                        // ACK finished, decide next state
                        if (!addr_match) begin
                            next_state = ST_IDLE;
                        end else if (!rw_dir) begin
                            // write transaction: next byte is pointer
                            next_state = ST_RX_BYTE;
                            bit_cnt   = 3'd7;
                            shift_reg = 8'd0;
                            rx_is_ptr = 1'b1;
                        end else begin
                            // read transaction: start transmitting
                            next_state = ST_TX_BYTE;
                            bit_cnt   = 3'd7;
                            // tx_shift will be loaded on falling edge of SCL
                        end
                        next_ack_phase = ACK_IDLE;
                    end
                endcase
            end

            ST_RX_BYTE: begin
                if (scl_rise && bit_cnt == 3'd0) begin
                    // byte received, move to ACK
                    next_state = ST_ACK_ADDR; // reuse ACK handling
                    next_ack_phase = ACK_IDLE;
                end
            end

            ST_TX_BYTE: begin
                if (scl_rise && bit_cnt == 3'd0) begin
                    // all bits sent, now wait for master ACK
                    next_state = ST_MASTER_ACK;
                end
            end

            ST_MASTER_ACK: begin
                if (scl_rise) begin
                    // master ACK/NACK sampled
                    if (sda_f == 1'b0) begin
                        // ACK: prepare next byte
                        next_state = ST_TX_BYTE;
                        bit_cnt   = 3'd7;
                    end else begin
                        // NACK: end transfer
                        next_state = ST_IDLE;
                    end
                end
            end

            default: begin
                next_state = ST_IDLE;
            end
        endcase
    end

endmodule
