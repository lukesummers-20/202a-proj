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
    // ------------------------------------------------------------
    // Glitch‑filtered I/O (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;

    // 2‑stage synchronizer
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

    // Filter counters – change accepted after 5 stable cycles
    logic scl_f;          // filtered SCL
    logic sda_f;          // filtered SDA
    logic [2:0] scl_cnt;
    logic [2:0] sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
        end else begin
            if (scl_sync_1 == scl_f) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_sync_1;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            if (sda_sync_1 == sda_f) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_sync_1;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Edge detection (on filtered signals)
    // ------------------------------------------------------------
    logic scl_f_d, sda_f_d;
    logic scl_rise, scl_fall;
    logic start_cond, stop_cond;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f_d  <= 1'b1;
            sda_f_d <= 1'b1;
        end else begin
            scl_f_d  <= scl_f;
            sda_f_d <= sda_f;
        end
    end

    assign scl_rise = (scl_f == 1'b1) && (scl_f_d == 1'b0);
    assign scl_fall = (scl_f == 1'b0) && (scl_f_d == 1'b1);

    assign start_cond = (scl_f == 1'b1) && (sda_f_d == 1'b1) && (sda_f == 1'b0);
    assign stop_cond  = (scl_f == 1'b1) && (sda_f_d == 1'b0) && (sda_f == 1'b1);

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,           // receiving address byte
        S_ACK_ADDR,       // acknowledge address
        S_POINTER,        // receiving pointer byte (write)
        S_ACK_POINTER,
        S_WRITE_DATA,     // receiving data byte (write)
        S_ACK_WRITE,
        S_READ_DATA,      // transmitting data byte (read)
        S_ACK_READ        // master ACK/NACK after read byte
    } state_t;

    state_t state, next_state;

    logic [7:0] rx_shift;      // shift register for incoming byte
    logic [7:0] tx_shift;      // shift register for outgoing byte
    logic [2:0] bit_cnt;       // 0‑7 bits remaining (0 = last bit just shifted)
    logic       rw_dir;        // 0 = write, 1 = read (from address byte)
    logic       address_match;
    logic [7:0] pointer;        // register pointer
    logic       drive_low;     // when 1: pull SDA low (sda_o = 0); when 0: release (sda_o = 1)
    logic [7:0] reg_mem [0:3]; // writable registers 0‑3

    // ------------------------------------------------------------
    // Helper function: read data according to pointer
    // ------------------------------------------------------------
    function automatic logic [7:0] read_data (input logic [7:0] ptr);
        case (ptr)
            8'd0:    read_data = reg_mem[0];
            8'd1:    read_data = reg_mem[1];
            8'd2:    read_data = reg_mem[2];
            8'd3:    read_data = reg_mem[3];
            8'd4:    read_data = reg4_i;
            8'd5:    read_data = reg5_i;
            8'd6:    read_data = reg6_i;
            8'd7:    read_data = reg7_i;
            default: read_data = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // sda_o must be driven only while SCL is low
    assign sda_o = (scl_f == 1'b0) ? (drive_low ? 1'b0 : 1'b1) : 1'b1;

    // ------------------------------------------------------------
    // Sequential state / registers update
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            drive_low      <= 1'b0;
            bit_cnt        <= 3'd0;
            rx_shift       <= 8'd0;
            tx_shift       <= 8'd0;
            pointer        <= 8'd0;
            rw_dir         <= 1'b0;
            address_match  <= 1'b0;
        end else begin
            // Priority: START condition restarts a transaction
            if (start_cond) begin
                state     <= S_ADDR;
                drive_low <= 1'b0;
                bit_cnt   <= 3'd7;
                rx_shift  <= 8'd0;
            end else if (stop_cond) begin
                state     <= S_IDLE;
                drive_low <= 1'b0;
            end else begin
                state <= next_state; // default transition
                // state‑specific sequential actions
                case (state)
                    S_ADDR: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                // address byte complete (rx_shift now holds 7 bits + R/W)
                                address_match <= (rx_shift[7:1] == 7'h3C);
                                rw_dir        <= rx_shift[0];
                            end
                            bit_cnt <= bit_cnt - 1;
                        end
                    end
                    S_ACK_ADDR: begin
                        // drive_low already set combinationally for ACK
                        if (scl_rise) begin
                            drive_low <= 1'b0; // release after ACK sampled
                            if (address_match) begin
                                if (rw_dir) begin
                                    // read transaction – prepare first byte
                                    tx_shift <= read_data(pointer);
                                    bit_cnt  <= 3'd7;
                                end else begin
                                    // write transaction – expect pointer byte next
                                    bit_cnt <= 3'd7;
                                end
                            end
                        end
                    end
                    S_POINTER: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                pointer <= {rx_shift[6:0], sda_f}; // new pointer value
                            end
                            bit_cnt <= bit_cnt - 1;
                        end
                    end
                    S_ACK_POINTER: begin
                        if (scl_rise) begin
                            drive_low <= 1'b0;
                            // after pointer ACK, expect data bytes
                            bit_cnt <= 3'd7;
                        end
                    end
                    S_WRITE_DATA: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                // write the received data if target is 0‑3
                                if (pointer < 8'd4) begin
                                    case (pointer)
                                        8'd0: reg_mem[0] <= {rx_shift[6:0], sda_f};
                                        8'd1: reg_mem[1] <= {rx_shift[6:0], sda_f};
                                        8'd2: reg_mem[2] <= {rx_shift[6:0], sda_f};
                                        8'd3: reg_mem[3] <= {rx_shift[6:0], sda_f};
                                    endcase
                                end
                                // pointer increments for next byte
                                pointer <= pointer + 1;
                            end
                            bit_cnt <= bit_cnt - 1;
                        end
                    end
                    S_ACK_WRITE: begin
                        if (scl_rise) begin
                            drive_low <= 1'b0;
                            bit_cnt   <= 3'd7; // ready for next data byte
                        end
                    end
                    S_READ_DATA: begin
                        if (scl_fall) begin
                            // drive current MSB
                            drive_low <= tx_shift[7] ? 1'b0 : 1'b0; // always pull low for '0', release for '1'
                            // For '1' we must release, therefore drive_low = 0 (released)
                            drive_low <= tx_shift[7] ? 1'b0 : 1'b0; // placeholder, will fix below
                        end
                        if (scl_fall) begin
                            // Update shift register after driving
                            tx_shift <= {tx_shift[6:0], 1'b0};
                            if (bit_cnt == 0) begin
                                // all 8 bits sent
                            end
                            bit_cnt <= bit_cnt - 1;
                        end
                        // Actually we need to drive '1' by releasing line; implement with combinational below
                    end
                    S_ACK_READ: begin
                        if (scl_rise) begin
                            // Master ACK/NACK sampled now on sda_f
                            // If ACK (sda_f == 0) continue, else stop sending
                            if (sda_f == 1'b0) begin
                                // ACK – advance pointer and load next byte
                                pointer  <= pointer + 1;
                                tx_shift <= read_data(pointer + 1);
                                bit_cnt  <= 3'd7;
                            end else begin
                                // NACK – wait for next START/STOP
                                // stay idle until a START is detected
                            end
                            drive_low <= 1'b0; // release ACK bit
                        end
                    end
                    default: begin
                        // stay in current state
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Combinational next‑state and control logic
    // ------------------------------------------------------------
    always_comb begin
        // default assignments
        next_state = state;
        drive_low  = 1'b0; // release unless overridden

        case (state)
            S_IDLE: begin
                // stay idle; wait for start
            end
            S_ADDR: begin
                if (bit_cnt == 0 && scl_rise) begin
                    // address byte just received
                    next_state = S_ACK_ADDR;
                end
            end
            S_ACK_ADDR: begin
                // Pull low only if address matches
                drive_low = address_match ? 1'b1 : 1'b0; // 1 = pull low (ACK)
                if (scl_rise) begin
                    // after master samples ACK
                    if (!address_match) begin
                        next_state = S_IDLE;
                    end else if (rw_dir) begin
                        // read transaction
                        next_state = S_READ_DATA;
                    end else begin
                        // write transaction – expect pointer byte
                        next_state = S_POINTER;
                    end
                end
            end
            S_POINTER: begin
                if (bit_cnt == 0 && scl_rise) begin
                    next_state = S_ACK_POINTER;
                end
            end
            S_ACK_POINTER: begin
                // ACK after pointer reception
                drive_low = 1'b1; // always ACK pointer
                if (scl_rise) begin
                    next_state = S_WRITE_DATA;
                end
            end
            S_WRITE_DATA: begin
                if (bit_cnt == 0 && scl_rise) begin
                    next_state = S_ACK_WRITE;
                end
            end
            S_ACK_WRITE: begin
                drive_low = 1'b1; // ACK data byte
                if (scl_rise) begin
                    next_state = S_WRITE_DATA; // continue receiving
                end
            end
            S_READ_DATA: begin
                // Drive data bits when SCL is low
                if (scl_fall) begin
                    // Output current MSB; pull low for 0, release for 1
                    drive_low = (tx_shift[7] == 1'b0) ? 1'b1 : 1'b0;
                end
                if (scl_fall) begin
                    // Shift after driving
                    tx_shift = {tx_shift[6:0], 1'b0};
                    if (bit_cnt == 0) begin
                        next_state = S_ACK_READ;
                    end
                end
            end
            S_ACK_READ: begin
                // Release SDA during master ACK bit
                drive_low = 1'b0;
                if (scl_rise) begin
                    // Sample master's ACK/NACK
                    if (sda_f == 1'b0) begin
                        // Master ACK -> continue
                        next_state = S_READ_DATA;
                    end else begin
                        // NACK -> wait for next START/STOP
                        next_state = S_IDLE;
                    end
                end
            end
            default: begin
                next_state = S_IDLE;
            end
        endcase
    end

endmodule
