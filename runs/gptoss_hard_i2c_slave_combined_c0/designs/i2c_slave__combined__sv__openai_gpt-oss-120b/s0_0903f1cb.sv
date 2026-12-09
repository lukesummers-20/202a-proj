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
    // Glitch‑filtered, debounced versions of SCL and SDA
    // --------------------------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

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

    // simple debounce: change must be stable for 5 clock cycles before being accepted
    logic [2:0] cnt_scl, cnt_sda;
    logic       stable_scl, stable_sda;
    logic       stable_scl_prev, stable_sda_prev;

    always_ff @(posedge clk) begin
        if (rst) begin
            stable_scl       <= 1'b1;
            cnt_scl          <= 3'd0;
        end else if (scl_sync1 != stable_scl) begin
            cnt_scl <= cnt_scl + 1'b1;
            if (cnt_scl == 3'd4) begin
                stable_scl <= scl_sync1;
                cnt_scl    <= 3'd0;
            end
        end else begin
            cnt_scl <= 3'd0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            stable_sda       <= 1'b1;
            cnt_sda          <= 3'd0;
        end else if (sda_sync1 != stable_sda) begin
            cnt_sda <= cnt_sda + 1'b1;
            if (cnt_sda == 3'd4) begin
                stable_sda <= sda_sync1;
                cnt_sda    <= 3'd0;
            end
        end else begin
            cnt_sda <= 3'd0;
        end
    end

    // previous stable values – used for edge detection
    always_ff @(posedge clk) begin
        if (rst) begin
            stable_scl_prev <= 1'b1;
            stable_sda_prev <= 1'b1;
        end else begin
            stable_scl_prev <= stable_scl;
            stable_sda_prev <= stable_sda;
        end
    end

    // edge pulses (single‑cycle)
    wire scl_rising  = (stable_scl_prev == 1'b0) && (stable_scl == 1'b1);
    wire scl_falling = (stable_scl_prev == 1'b1) && (stable_scl == 1'b0);
    wire sda_rising  = (stable_sda_prev == 1'b0) && (stable_sda == 1'b1);
    wire sda_falling = (stable_sda_prev == 1'b1) && (stable_sda == 1'b0);

    // START / STOP detection (conditioned on SCL being high)
    wire start_cond = sda_falling && (stable_scl == 1'b1);
    wire stop_cond  = sda_rising  && (stable_scl == 1'b1);

    // --------------------------------------------------------------------
    // Registers and FSM
    // --------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,          // receiving address byte
        S_ACK,           // sending ACK (common for address, pointer, data)
        S_WRITE_PTR,     // receiving register pointer (write direction)
        S_WRITE_DATA,    // receiving data bytes (write direction)
        S_READ_SEND,    // transmitting data byte (read direction)
        S_READ_ACK,      // waiting for master ACK after a transmitted byte
        S_IGNORE         // ignore everything until next START (wrong address)
    } state_t;

    state_t state, next_state;

    logic [7:0] shift_reg;          // shift register for incoming byte
    logic [2:0] bit_cnt;            // counts bits 0‑7
    logic       ack_to_send;        // drives ACK low for one SCL low period
    logic       dir_read;           // 1 = read transfer, 0 = write transfer
    logic [7:0] address_byte;
    logic       address_match;
    logic [7:0] ptr;                // register pointer
    logic [7:0] tx_byte;            // byte being transmitted in read mode
    logic       master_ack;         // sampled master ACK (1 = ACK, 0 = NACK)

    // internal storage for RW registers
    logic [7:0] reg0, reg1, reg2, reg3;

    // drive the module outputs
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;
    assign sda_o   = sda_out_reg;

    // --------------------------------------------------------------------
    // Output driver register (must only change when SCL is low)
    // --------------------------------------------------------------------
    logic sda_out_reg;

    // --------------------------------------------------------------------
    // Main sequential process
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            sda_out_reg    <= 1'b1;
            shift_reg      <= 8'd0;
            bit_cnt        <= 3'd0;
            ack_to_send    <= 1'b0;
            dir_read       <= 1'b0;
            address_match  <= 1'b0;
            address_byte   <= 8'd0;
            ptr            <= 8'd0;
            tx_byte        <= 8'd0;
            master_ack     <= 1'b0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            // ----------------------------------------------------------------
            // START / STOP handling – overrides everything else
            // ----------------------------------------------------------------
            if (start_cond) begin
                state       <= S_ADDR;
                bit_cnt     <= 3'd0;
                shift_reg   <= 8'd0;
                ack_to_send <= 1'b0;
                sda_out_reg <= 1'b1;    // release line
            end else if (stop_cond) begin
                state       <= S_IDLE;
                sda_out_reg <= 1'b1;    // release line
                ack_to_send <= 1'b0;
            end else begin
                // ----------------------------------------------------------------
                // ACK handling (common for address, pointer, data)
                // ----------------------------------------------------------------
                if (ack_to_send) begin
                    // drive ACK low when SCL is low
                    if (scl_falling) begin
                        sda_out_reg <= 1'b0;
                    end
                    if (scl_rising) begin
                        sda_out_reg <= 1'b1;   // release after ACK pulse
                        ack_to_send <= 1'b0;
                        // transition after ACK depending on current state
                        case (state)
                            S_ACK: begin
                                if (address_match) begin
                                    if (dir_read) begin
                                        // read transfer – prepare first byte
                                        case (ptr)
                                            8'd0: tx_byte <= reg0;
                                            8'd1: tx_byte <= reg1;
                                            8'd2: tx_byte <= reg2;
                                            8'd3: tx_byte <= reg3;
                                            8'd4: tx_byte <= reg4_i;
                                            8'd5: tx_byte <= reg5_i;
                                            8'd6: tx_byte <= reg6_i;
                                            8'd7: tx_byte <= reg7_i;
                                            default: tx_byte <= 8'd0;
                                        endcase
                                        bit_cnt <= 3'd0;
                                        state   <= S_READ_SEND;
                                    end else begin
                                        // write direction – next byte is pointer
                                        state <= S_WRITE_PTR;
                                    end
                                end else begin
                                    // not addressed – go idle
                                    state <= S_IDLE;
                                end
                            end
                            S_WRITE_PTR: begin
                                // after ACK of pointer – start data writes
                                state <= S_WRITE_DATA;
                            end
                            S_WRITE_DATA: begin
                                // after each data byte ACK – stay in write data state
                                state <= S_WRITE_DATA;
                            end
                            default: ;
                        endcase
                    end
                end else begin
                    // ----------------------------------------------------------------
                    // Normal FSM operation when not sending ACK
                    // ----------------------------------------------------------------
                    case (state)
                        // ------------------------------------------------------------
                        // Receive address byte
                        // ------------------------------------------------------------
                        S_ADDR: begin
                            if (scl_rising) begin
                                shift_reg <= {shift_reg[6:0], stable_sda};
                                bit_cnt   <= bit_cnt + 1'b1;
                                if (bit_cnt == 3'd7) begin
                                    // after this rising edge we have the full address byte
                                    address_byte  <= {shift_reg[6:0], stable_sda};
                                    address_match <= ( {shift_reg[6:0], stable_sda}[7:1] == 7'h3C );
                                    dir_read      <= {shift_reg[6:0], stable_sda}[0];
                                end
                            end
                            if (scl_falling && bit_cnt == 3'd8) begin
                                // start ACK pulse (only if address matches)
                                ack_to_send <= address_match;
                                state       <= S_ACK;
                            end
                        end
                        // ------------------------------------------------------------
                        // Receive register pointer (write direction)
                        // ------------------------------------------------------------
                        S_WRITE_PTR: begin
                            if (scl_rising) begin
                                shift_reg <= {shift_reg[6:0], stable_sda};
                                bit_cnt   <= bit_cnt + 1'b1;
                                if (bit_cnt == 3'd7) begin
                                    ptr <= {shift_reg[6:0], stable_sda};
                                end
                            end
                            if (scl_falling && bit_cnt == 3'd8) begin
                                ack_to_send <= 1'b1;   // always ACK pointer byte
                                state       <= S_ACK;
                            end
                        end
                        // ------------------------------------------------------------
                        // Receive data bytes (write direction)
                        // ------------------------------------------------------------
                        S_WRITE_DATA: begin
                            if (scl_rising) begin
                                shift_reg <= {shift_reg[6:0], stable_sda};
                                bit_cnt   <= bit_cnt + 1'b1;
                                if (bit_cnt == 3'd7) begin
                                    // write to register if applicable
                                    case (ptr)
                                        8'd0: reg0 <= {shift_reg[6:0], stable_sda};
                                        8'd1: reg1 <= {shift_reg[6:0], stable_sda};
                                        8'd2: reg2 <= {shift_reg[6:0], stable_sda};
                                        8'd3: reg3 <= {shift_reg[6:0], stable_sda};
                                        default: ; // write to read‑only or undefined registers is ignored
                                    endcase
                                    // pointer increment (wrap automatically)
                                    ptr <= ptr + 1'b1;
                                end
                            end
                            if (scl_falling && bit_cnt == 3'd8) begin
                                ack_to_send <= 1'b1;
                                state       <= S_ACK;
                            end
                        end
                        // ------------------------------------------------------------
                        // Transmit a data byte (read direction)
                        // ------------------------------------------------------------
                        S_READ_SEND: begin
                            // drive data bit during SCL low
                            if (scl_falling) begin
                                sda_out_reg <= tx_byte[7 - bit_cnt];
                            end
                            // advance bit counter on SCL high
                            if (scl_rising) begin
                                if (bit_cnt == 3'd7) begin
                                    // all 8 bits have been sent – release line for ACK bit
                                    sda_out_reg <= 1'b1;
                                    state        <= S_READ_ACK;
                                end else begin
                                    bit_cnt <= bit_cnt + 1'b1;
                                end
                            end
                        end
                        // ------------------------------------------------------------
                        // Wait for master's ACK/NACK after a transmitted byte
                        // ------------------------------------------------------------
                        S_READ_ACK: begin
                            if (scl_rising) begin
                                master_ack <= ~stable_sda;          // master pulls low for ACK
                                if (~stable_sda) begin              // ACK received
                                    // increment pointer
                                    ptr <= ptr + 1'b1;
                                    // load next byte
                                    case (ptr)
                                        8'd0: tx_byte <= reg0;
                                        8'd1: tx_byte <= reg1;
                                        8'd2: tx_byte <= reg2;
                                        8'd3: tx_byte <= reg3;
                                        8'd4: tx_byte <= reg4_i;
                                        8'd5: tx_byte <= reg5_i;
                                        8'd6: tx_byte <= reg6_i;
                                        8'd7: tx_byte <= reg7_i;
                                        default: tx_byte <= 8'd0;
                                    endcase
                                    bit_cnt <= 3'd0;
                                    state   <= S_READ_SEND;
                                end else begin
                                    // NACK – stop sending
                                    state <= S_IDLE;
                                end
                            end
                        end
                        // ------------------------------------------------------------
                        // Ignore everything (wrong address)
                        // ------------------------------------------------------------
                        S_IGNORE: begin
                            // stay here until a START is seen (handled at top)
                        end
                        // ------------------------------------------------------------
                        // Idle – nothing to do
                        // ------------------------------------------------------------
                        S_IDLE: begin
                            // wait for START
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
