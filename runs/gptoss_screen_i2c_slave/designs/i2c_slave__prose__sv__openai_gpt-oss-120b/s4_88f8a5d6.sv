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
    // Glitch‑filtered SCL and SDA (ignore pulses ≤ 4 clk cycles)
    // ------------------------------------------------------------
    logic scl_sync_0, scl_sync_1, scl_filt;
    logic [2:0] scl_cnt;
    logic sda_sync_0, sda_sync_1, sda_filt;
    logic [2:0] sda_cnt;

    // SCL filter
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync_0 <= 1'b1;
            scl_sync_1 <= 1'b1;
            scl_filt   <= 1'b1;
            scl_cnt    <= 3'd0;
        end else begin
            scl_sync_0 <= scl;
            scl_sync_1 <= scl_sync_0;
            if (scl_sync_1 == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 1;
                if (scl_cnt == 3'd4) begin
                    scl_filt <= scl_sync_1;
                    scl_cnt  <= 3'd0;
                end
            end
        end
    end

    // SDA filter
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_sync_0 <= 1'b1;
            sda_sync_1 <= 1'b1;
            sda_filt   <= 1'b1;
            sda_cnt    <= 3'd0;
        end else begin
            sda_sync_0 <= sda_i;
            sda_sync_1 <= sda_sync_0;
            if (sda_sync_1 == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 1;
                if (sda_cnt == 3'd4) begin
                    sda_filt <= sda_sync_1;
                    sda_cnt  <= 3'd0;
                end
            end
        end
    end

    // Edge detection on filtered signals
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
    logic scl_rising, scl_falling;
    assign scl_rising  =  ~scl_filt_d &  scl_filt;
    assign scl_falling =   scl_filt_d & ~scl_filt;

    // START = falling SDA while SCL high, STOP = rising SDA while SCL high
    logic start_det, stop_det;
    assign start_det =  scl_filt &  sda_filt_d & ~sda_filt;
    assign stop_det  =  scl_filt & ~sda_filt_d &  sda_filt;

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receive address byte
        S_ADDR_ACK,      // ACK/NACK address
        S_WR_PTR,        // receive register pointer
        S_WR_PTR_ACK,
        S_WR_DATA,       // receive data byte(s) for write
        S_WR_DATA_ACK,
        S_RD_DATA,       // transmit data byte(s) for read
        S_RD_ACK         // master ACK/NACK after a read byte
    } state_t;

    state_t state, nxt_state;

    // Bit counter (0..7) for the current byte
    logic [2:0] bit_cnt, nxt_bit_cnt;

    // Byte registers
    logic [7:0] byte_rx, nxt_byte_rx; // shift register for incoming byte
    logic [7:0] ptr, nxt_ptr;        // register pointer

    // Helper signals
    logic [6:0] addr_bits;
    logic       rw_bit;
    logic       addr_match;
    assign addr_bits  = byte_rx[7:1];
    assign rw_bit     = byte_rx[0];
    assign addr_match = (addr_bits == 7'b0111100); // 0x3C

    // Data bit to drive during read
    logic data_bit;
    always_comb begin
        case (ptr)
            8'd0: data_bit = reg0_o[bit_cnt];
            8'd1: data_bit = reg1_o[bit_cnt];
            8'd2: data_bit = reg2_o[bit_cnt];
            8'd3: data_bit = reg3_o[bit_cnt];
            8'd4: data_bit = reg4_i[bit_cnt];
            8'd5: data_bit = reg5_i[bit_cnt];
            8'd6: data_bit = reg6_i[bit_cnt];
            8'd7: data_bit = reg7_i[bit_cnt];
            default: data_bit = 1'b0;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic (state registers, counters, byte registers)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd7;
            byte_rx    <= 8'd0;
            ptr        <= 8'd0;
            sda_o     <= 1'b1;            // release line after reset
        end else begin
            // Priority: START overrides everything, STOP forces idle
            if (start_det) begin
                state   <= S_ADDR;
                bit_cnt <= 3'd7;
                byte_rx <= 8'd0;
            end else if (stop_det) begin
                state   <= S_IDLE;
                // line released in combinational block below
            end else begin
                state   <= nxt_state;
                bit_cnt <= nxt_bit_cnt;
                byte_rx <= nxt_byte_rx;
                ptr    <= nxt_ptr;
            end
        end
    end

    // ------------------------------------------------------------
    // Next‑state logic (combinational)
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        nxt_state   = state;
        nxt_bit_cnt = bit_cnt;
        nxt_byte_rx = byte_rx;
        nxt_ptr     = ptr;

        case (state)
            S_IDLE: begin
                // stay idle; transition only on start_det (handled above)
                nxt_state = S_IDLE;
            end

            S_ADDR: begin
                if (scl_rising) begin
                    nxt_byte_rx = {byte_rx[6:0], sda_filt};
                    if (bit_cnt == 0) begin
                        nxt_state   = S_ADDR_ACK;
                        nxt_bit_cnt = 3'd7; // prepare for ACK pulse count (not used)
                    end else begin
                        nxt_bit_cnt = bit_cnt - 1;
                    end
                end
            end

            S_ADDR_ACK: begin
                // ACK (or NACK) is transmitted on the 9th SCL pulse.
                // The line is driven low only if address matches.
                if (scl_rising) begin
                    if (addr_match) begin
                        // move to next phase depending on R/W bit
                        if (rw_bit) begin
                            // Read transaction
                            nxt_state   = S_RD_DATA;
                            nxt_bit_cnt = 3'd7; // start transmitting MSB
                        end else begin
                            // Write transaction
                            nxt_state   = S_WR_PTR;
                            nxt_bit_cnt = 3'd7;
                        end
                    end else begin
                        // Not our address – go idle after this ACK/NACK pulse
                        nxt_state = S_IDLE;
                    end
                end
            end

            // ------------------ WRITE path ------------------
            S_WR_PTR: begin
                if (scl_rising) begin
                    nxt_byte_rx = {byte_rx[6:0], sda_filt};
                    if (bit_cnt == 0) begin
                        nxt_state   = S_WR_PTR_ACK;
                        nxt_bit_cnt = 3'd7;
                    end else begin
                        nxt_bit_cnt = bit_cnt - 1;
                    end
                end
            end

            S_WR_PTR_ACK: begin
                if (scl_rising) begin
                    nxt_ptr = byte_rx;              // store pointer
                    nxt_state   = S_WR_DATA;
                    nxt_bit_cnt = 3'd7;
                end
            end

            S_WR_DATA: begin
                if (scl_rising) begin
                    nxt_byte_rx = {byte_rx[6:0], sda_filt};
                    if (bit_cnt == 0) begin
                        nxt_state   = S_WR_DATA_ACK;
                        nxt_bit_cnt = 3'd7;
                    end else begin
                        nxt_bit_cnt = bit_cnt - 1;
                    end
                end
            end

            S_WR_DATA_ACK: begin
                if (scl_rising) begin
                    // Write to registers 0‑3 if pointer in range
                    case (ptr)
                        8'd0: reg0_o = byte_rx;
                        8'd1: reg1_o = byte_rx;
                        8'd2: reg2_o = byte_rx;
                        8'd3: reg3_o = byte_rx;
                        default: ; // write ignored for other addresses
                    endcase
                    nxt_ptr = ptr + 1;                // increment pointer
                    nxt_state   = S_WR_DATA;          // ready for next data byte
                    nxt_bit_cnt = 3'd7;
                end
            end

            // ------------------ READ path ------------------
            S_RD_DATA: begin
                // Data bits are driven combinationally (see sda_o logic below)
                if (scl_rising) begin
                    if (bit_cnt == 0) begin
                        nxt_state   = S_RD_ACK;      // wait for master ACK/NACK
                        nxt_bit_cnt = 3'd7;           // will be reused for next byte
                    end else begin
                        nxt_bit_cnt = bit_cnt - 1;
                    end
                end
            end

            S_RD_ACK: begin
                if (scl_rising) begin
                    // Master ACK = SDA low, NACK = SDA high
                    if (sda_filt == 1'b0) begin
                        // ACK – continue with next byte
                        nxt_ptr = ptr + 1;
                        nxt_state   = S_RD_DATA;
                        nxt_bit_cnt = 3'd7;
                    end else begin
                        // NACK – stop sending, wait for next START
                        nxt_state = S_IDLE;
                    end
                end
            end

            default: begin
                nxt_state = S_IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------
    // Output driver for SDA (open‑drain)
    // ------------------------------------------------------------
    logic sda_o_next;
    always_comb begin
        // default released
        sda_o_next = 1'b1;

        case (state)
            S_ADDR_ACK: begin
                sda_o_next = addr_match ? 1'b0 : 1'b1; // ACK only on match
            end
            S_WR_PTR_ACK,
            S_WR_DATA_ACK: begin
                sda_o_next = 1'b0; // always ACK these bytes
            end
            S_RD_DATA: begin
                // drive current data bit
                sda_o_next = data_bit;
            end
            default: sda_o_next = 1'b1;
        endcase
    end

    // Register the output (ensures changes only while SCL is low)
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o <= 1'b1;
        end else begin
            sda_o <= sda_o_next;
        end
    end

endmodule
