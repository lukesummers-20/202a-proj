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
    // 1. Synchronise asynchronous inputs
    // ------------------------------------------------------------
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

    // ------------------------------------------------------------
    // 2. Glitch filter – ignore pulses ≤ 4 cycles
    // ------------------------------------------------------------
    logic stable_scl, stable_sda;
    logic [2:0] scl_cnt, sda_cnt; // count up to 5

    // scl filter
    always_ff @(posedge clk) begin
        if (rst) begin
            stable_scl <= 1'b1;
            scl_cnt    <= 3'd0;
        end else begin
            if (scl_sync1 == stable_scl) begin
                if (scl_cnt < 3'd5) scl_cnt <= scl_cnt + 1;
            end else begin
                scl_cnt <= 3'd0;
            end
            if (scl_cnt == 3'd5) stable_scl <= scl_sync1;
        end
    end

    // sda filter
    always_ff @(posedge clk) begin
        if (rst) begin
            stable_sda <= 1'b1;
            sda_cnt    <= 3'd0;
        end else begin
            if (sda_sync1 == stable_sda) begin
                if (sda_cnt < 3'd5) sda_cnt <= sda_cnt + 1;
            end else begin
                sda_cnt <= 3'd0;
            end
            if (sda_cnt == 3'd5) stable_sda <= sda_sync1;
        end
    end

    // ------------------------------------------------------------
    // 3. Edge detection on filtered signals
    // ------------------------------------------------------------
    logic prev_scl, prev_sda;
    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= stable_scl;
            prev_sda <= stable_sda;
        end
    end

    wire scl_rising  = (prev_scl == 1'b0) && (stable_scl == 1'b1);
    wire scl_falling = (prev_scl == 1'b1) && (stable_scl == 1'b0);
    wire start_cond  = (stable_scl == 1'b1) && (prev_sda == 1'b1) && (stable_sda == 1'b0);
    wire stop_cond   = (stable_scl == 1'b1) && (prev_sda == 1'b0) && (stable_sda == 1'b1);

    // ------------------------------------------------------------
    // 4. Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,               // receive address byte
        S_ACK_ADDR,           // drive ACK/NACK for address
        S_ACK_WAIT,           // wait for ACK bit to complete
        S_RX,                 // receive pointer or data byte (write direction)
        S_ACK_RX,             // ACK after received byte
        S_ACK_RX_WAIT,        // wait for ACK bit to complete
        S_TX,                 // transmit a data byte (read direction)
        S_TX_ACK_RELEASE,     // release line for master ACK after tx byte
        S_TX_MASTER_ACK,      // sample master ACK/NACK
        S_IGNORE              // address mismatch – ignore until next START
    } state_t;

    state_t state, next_state;

    // bit counters
    logic [2:0] bit_cnt;               // 7..0
    // shift registers
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;
    // address related
    logic [7:0] addr_byte;
    logic       addr_match;
    logic       rw_dir;                // 0 = write, 1 = read
    // register pointer
    logic [7:0] ptr;
    // first byte after address (pointer) flag
    logic       first_byte_after_addr;
    // write registers 0..3
    logic [7:0] reg_mem [0:3];

    // ------------------------------------------------------------
    // 5. Assign outputs
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // ------------------------------------------------------------
    // 6. Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin : FSM
        if (rst) begin
            state                 <= S_IDLE;
            sda_o                <= 1'b1;
            ptr                  <= 8'd0;
            first_byte_after_addr<= 1'b1;
            addr_match           <= 1'b0;
            rw_dir               <= 1'b0;
            // registers are unspecified after reset – keep unknown values
        end else begin
            // Global conditions: START and STOP have priority
            if (start_cond) begin
                state                 <= S_ADDR;
                bit_cnt               <= 3'd7;
                rx_shift              <= 8'd0;
                first_byte_after_addr <= 1'b1;
                sda_o                <= 1'b1; // release bus
            end else if (stop_cond) begin
                state <= S_IDLE;
                sda_o <= 1'b1; // release bus
            end else begin
                // default: keep sda_o unchanged
                case (state)
                    // ------------------------------------------------
                    S_IDLE: begin
                        // stay idle until start_cond (handled above)
                    end

                    // ------------------------------------------------
                    // Receive address byte
                    S_ADDR: begin
                        if (scl_rising) begin
                            rx_shift[bit_cnt] <= stable_sda;
                            if (bit_cnt == 3'd0) begin
                                addr_byte <= {rx_shift[7:1], stable_sda};
                                state     <= S_ACK_ADDR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end

                    // ------------------------------------------------
                    // Drive ACK/NACK for address
                    S_ACK_ADDR: begin
                        if (scl_falling) begin
                            // evaluate address
                            addr_match <= (addr_byte[7:1] == 7'h3C);
                            rw_dir     <= addr_byte[0];
                            sda_o      <= addr_match ? 1'b0 : 1'b1; // ACK low if match
                            state      <= S_ACK_WAIT;
                        end
                    end

                    // ------------------------------------------------
                    // Wait for the ACK bit to finish (master samples during high)
                    S_ACK_WAIT: begin
                        if (scl_rising) begin
                            sda_o <= 1'b1; // release after ACK high period
                            if (addr_match) begin
                                // decide next state based on R/W
                                if (rw_dir) begin
                                    // READ transaction – prepare first transmit byte
                                    // load tx_shift from pointed register
                                    case (ptr)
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
                                    bit_cnt <= 3'd7;
                                    state   <= S_TX;
                                end else begin
                                    // WRITE transaction – expect pointer byte
                                    first_byte_after_addr <= 1'b1;
                                    bit_cnt               <= 3'd7;
                                    rx_shift              <= 8'd0;
                                    state                 <= S_RX;
                                end
                            end else begin
                                state <= S_IGNORE; // address mismatch
                            end
                        end
                    end

                    // ------------------------------------------------
                    // Receive data byte (pointer or register data) – write direction
                    S_RX: begin
                        if (scl_rising) begin
                            rx_shift[bit_cnt] <= stable_sda;
                            if (bit_cnt == 3'd0) begin
                                state <= S_ACK_RX;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end

                    // ------------------------------------------------
                    // ACK after a received byte
                    S_ACK_RX: begin
                        if (scl_falling) begin
                            sda_o <= 1'b0; // always ACK write bytes
                            // process the received byte
                            if (first_byte_after_addr) begin
                                ptr <= rx_shift;               // store pointer
                                first_byte_after_addr <= 1'b0; // subsequent bytes are data
                            end else begin
                                // write to register if within 0..3
                                if (ptr[2:0] <= 3'd3) begin
                                    reg_mem[ptr[1:0]] <= rx_shift;
                                end
                                // increment pointer (wrap automatically)
                                ptr <= ptr + 8'd1;
                            end
                            state <= S_ACK_RX_WAIT;
                        end
                    end

                    // ------------------------------------------------
                    // Wait for ACK bit to finish (master samples)
                    S_ACK_RX_WAIT: begin
                        if (scl_rising) begin
                            sda_o <= 1'b1; // release line after ACK
                            // stay in receive mode for next byte
                            bit_cnt  <= 3'd7;
                            rx_shift <= 8'd0;
                            state    <= S_RX;
                        end
                    end

                    // ------------------------------------------------
                    // Transmit a byte (read direction)
                    S_TX: begin
                        if (scl_falling) begin
                            sda_o <= tx_shift[bit_cnt];
                            if (bit_cnt == 3'd0) begin
                                state <= S_TX_ACK_RELEASE;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end

                    // ------------------------------------------------
                    // Release line for master ACK after transmitted byte
                    S_TX_ACK_RELEASE: begin
                        if (scl_falling) begin
                            sda_o <= 1'b1; // release during ACK bit
                            state <= S_TX_MASTER_ACK;
                        end
                    end

                    // ------------------------------------------------
                    // Sample master ACK/NACK
                    S_TX_MASTER_ACK: begin
                        if (scl_rising) begin
                            // master drives SDA during high; 0 = ACK, 1 = NACK
                            if (stable_sda == 1'b0) begin
                                // ACK – prepare next byte
                                ptr <= ptr + 8'd1;
                                // load next byte
                                case (ptr)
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
                                bit_cnt <= 3'd7;
                                state   <= S_TX;
                            end else begin
                                // NACK – stop transmission, wait for next START
                                state <= S_IDLE;
                            end
                        end
                    end

                    // ------------------------------------------------
                    // Ignore all bus activity after address mismatch
                    S_IGNORE: begin
                        // stay here until a new START is detected (handled globally)
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
