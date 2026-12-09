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
    // Synchronizers for noisy async lines
    // ------------------------------------------------------------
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

    // ------------------------------------------------------------
    // Glitch filter (ignore pulses <= 4 clk cycles)
    // ------------------------------------------------------------
    logic filtered_scl, filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;
            scl_cnt      <= 3'd0;
        end else begin
            if (scl_sync_1 == filtered_scl) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == 3'd4) begin
                    filtered_scl <= scl_sync_1;
                    scl_cnt      <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_sda <= 1'b1;
            sda_cnt      <= 3'd0;
        end else begin
            if (sda_sync_1 == filtered_sda) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == 3'd4) begin
                    filtered_sda <= sda_sync_1;
                    sda_cnt      <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Edge detection on filtered signals
    // ------------------------------------------------------------
    logic prev_scl, prev_sda;
    logic scl_rising, scl_falling, sda_rising, sda_falling;

    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= filtered_scl;
            prev_sda <= filtered_sda;
        end
    end

    assign scl_rising  = ( filtered_scl && !prev_scl );
    assign scl_falling = ( !filtered_scl && prev_scl );
    assign sda_rising  = ( filtered_sda && !prev_sda );
    assign sda_falling = ( !filtered_sda && prev_sda );

    // ------------------------------------------------------------
    // START / STOP detection
    // ------------------------------------------------------------
    logic start_det, stop_det;

    assign start_det = sda_falling && filtered_scl; // SDA falling while SCL high
    assign stop_det  = sda_rising  && filtered_scl; // SDA rising while SCL high

    // ------------------------------------------------------------
    // Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WR_PTR,
        S_WR_ACK,
        S_WR_DATA,
        S_WR_DATA_ACK,
        S_RD_TX,
        S_RD_ACK_WAIT
    } state_t;

    state_t          state, next_state;
    logic [2:0]      bit_cnt;          // counts 0..7 within a byte
    logic [2:0]      tx_bit_cnt;       // for read transmission
    logic [7:0]      rx_shift;
    logic [7:0]      tx_shift;
    logic [7:0]      ptr;              // register pointer
    logic            direction;        // 0 = write, 1 = read
    logic            address_match;    // address matched (0x3C)
    logic [7:0]      reg_mem [0:3];    // readable/writable registers 0..3

    // ------------------------------------------------------------
    // Helper functions
    // ------------------------------------------------------------
    function automatic logic [7:0] read_byte (input logic [7:0] p);
        case (p)
            8'd0:   read_byte = reg_mem[0];
            8'd1:   read_byte = reg_mem[1];
            8'd2:   read_byte = reg_mem[2];
            8'd3:   read_byte = reg_mem[3];
            8'd4:   read_byte = reg4_i;
            8'd5:   read_byte = reg5_i;
            8'd6:   read_byte = reg6_i;
            8'd7:   read_byte = reg7_i;
            default: read_byte = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Sequential logic (state machine, counters, registers)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            next_state     <= S_IDLE;
            bit_cnt        <= 3'd0;
            tx_bit_cnt     <= 3'd0;
            rx_shift       <= 8'd0;
            tx_shift       <= 8'd0;
            ptr            <= 8'd0;
            direction      <= 1'b0;
            address_match  <= 1'b0;
            sda_o          <= 1'b1; // released
            // registers 0..3 undefined per spec; initialise to zero for synthesis friendliness
            reg_mem[0] <= 8'd0;
            reg_mem[1] <= 8'd0;
            reg_mem[2] <= 8'd0;
            reg_mem[3] <= 8'd0;
        end else begin
            // default: stay in current state unless changed below
            state <= next_state;

            // START condition overrides everything
            if (start_det) begin
                next_state   <= S_ADDR;
                bit_cnt      <= 3'd0;
                tx_bit_cnt   <= 3'd0;
                address_match <= 1'b0;
                direction    <= 1'b0;
                sda_o        <= 1'b1; // release line
            end else if (stop_det) begin
                next_state   <= S_IDLE;
                sda_o        <= 1'b1; // release line
            end else begin
                case (state)
                    // ----------------------------------------------------
                    // Receive address byte
                    // ----------------------------------------------------
                    S_ADDR: begin
                        if (scl_rising) begin
                            rx_shift[7 - bit_cnt] <= filtered_sda;
                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                next_state <= S_ACK_ADDR;
                            end
                        end
                    end

                    // ----------------------------------------------------
                    // Acknowledge address
                    // ----------------------------------------------------
                    S_ACK_ADDR: begin
                        // Drive ACK/NACK during SCL low (falling edge)
                        if (scl_falling) begin
                            address_match <= (rx_shift[7:1] == 7'h3C);
                            if (address_match) begin
                                direction   <= rx_shift[0];
                                sda_o       <= 1'b0; // ACK
                            end else begin
                                sda_o       <= 1'b1; // NACK
                            end
                        end
                        // After ACK bit completes (rising edge) decide next state
                        if (scl_rising) begin
                            sda_o <= 1'b1; // release after ACK bit
                            if (address_match) begin
                                if (direction) begin
                                    // READ transfer
                                    tx_shift   <= read_byte(ptr);
                                    tx_bit_cnt <= 3'd0;
                                    next_state <= S_RD_TX;
                                end else begin
                                    // WRITE transfer: next byte will be pointer
                                    next_state <= S_WR_PTR;
                                end
                            end else begin
                                next_state <= S_IDLE;
                            end
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ----------------------------------------------------
                    // Receive pointer byte (write transfer)
                    // ----------------------------------------------------
                    S_WR_PTR: begin
                        if (scl_rising) begin
                            rx_shift[7 - bit_cnt] <= filtered_sda;
                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                next_state <= S_WR_ACK;
                            end
                        end
                    end

                    // ----------------------------------------------------
                    // Acknowledge pointer byte
                    // ----------------------------------------------------
                    S_WR_ACK: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0; // ACK
                            ptr   <= rx_shift; // store pointer
                        end
                        if (scl_rising) begin
                            sda_o <= 1'b1; // release
                            next_state <= S_WR_DATA;
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ----------------------------------------------------
                    // Receive data byte (write transfer)
                    // ----------------------------------------------------
                    S_WR_DATA: begin
                        if (scl_rising) begin
                            rx_shift[7 - bit_cnt] <= filtered_sda;
                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                next_state <= S_WR_DATA_ACK;
                            end
                        end
                    end

                    // ----------------------------------------------------
                    // Acknowledge data byte and store it if applicable
                    // ----------------------------------------------------
                    S_WR_DATA_ACK: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0; // ACK
                            // store into registers 0..3 if pointer in range
                            if (ptr <= 8'd3) begin
                                reg_mem[ptr[1:0]] <= rx_shift;
                            end
                        end
                        if (scl_rising) begin
                            sda_o <= 1'b1; // release
                            ptr   <= ptr + 1'b1; // advance pointer (wrap naturally)
                            next_state <= S_WR_DATA;
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ----------------------------------------------------
                    // Transmit byte (read transfer)
                    // ----------------------------------------------------
                    S_RD_TX: begin
                        // Drive output bit during SCL low
                        if (scl_falling) begin
                            sda_o <= tx_shift[7 - tx_bit_cnt];
                        end
                        // Capture master's sampling on rising edge
                        if (scl_rising) begin
                            tx_bit_cnt <= tx_bit_cnt + 1'b1;
                            if (tx_bit_cnt == 3'd7) begin
                                next_state <= S_RD_ACK_WAIT;
                            end
                        end
                    end

                    // ----------------------------------------------------
                    // Wait for master's ACK after a transmitted byte
                    // ----------------------------------------------------
                    S_RD_ACK_WAIT: begin
                        // Release line during ACK clock from master
                        if (scl_falling) begin
                            sda_o <= 1'b1;
                        end
                        if (scl_rising) begin
                            if (filtered_sda == 1'b0) begin
                                // Master ACKed, continue with next byte
                                ptr        <= ptr + 1'b1;
                                tx_shift   <= read_byte(ptr + 1'b1); // next byte
                                tx_bit_cnt <= 3'd0;
                                next_state <= S_RD_TX;
                            end else begin
                                // Master NACK -> idle until next START
                                next_state <= S_IDLE;
                            end
                        end
                    end

                    // ----------------------------------------------------
                    // Idle state (nothing driving the bus)
                    // ----------------------------------------------------
                    S_IDLE: begin
                        // Keep line released
                        sda_o <= 1'b1;
                    end

                    default: begin
                        next_state <= S_IDLE;
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
