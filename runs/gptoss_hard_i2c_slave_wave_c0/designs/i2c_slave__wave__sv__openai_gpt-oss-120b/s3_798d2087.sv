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
    // Glitch filter (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    logic filtered_scl, filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;      // I²C idle high
            filtered_sda <= 1'b1;
            scl_cnt      <= 3'd0;
            sda_cnt      <= 3'd0;
        end else begin
            // SCL filter
            if (scl == filtered_scl) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) filtered_scl <= scl;
            end
            // SDA filter
            if (sda_i == filtered_sda) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) filtered_sda <= sda_i;
            end
        end
    end

    // ------------------------------------------------------------
    // Edge detection on filtered signals
    // ------------------------------------------------------------
    logic prev_scl, prev_sda;
    logic scl_rise, scl_fall, sda_rise, sda_fall;

    always_ff @(posedge clk) begin
        if (rst) begin
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= filtered_scl;
            prev_sda <= filtered_sda;
        end
    end

    assign scl_rise =  filtered_scl && !prev_scl;
    assign scl_fall = !filtered_scl &&  prev_scl;
    assign sda_rise =  filtered_sda && !prev_sda;
    assign sda_fall = !filtered_sda &&  prev_sda;

    // ------------------------------------------------------------
    // Slave state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WRITE,
        S_ACK_WRITE,
        S_READ,
        S_WAIT_MASTER_ACK,
        S_IGNORE
    } state_t;

    state_t   state, next_state;

    // counters & registers
    logic [2:0]  bit_cnt;          // counts bits 0..7
    logic [7:0]  addr_shift;       // shifting address byte
    logic [7:0]  data_shift;       // shifting data to transmit
    logic [7:0]  recv_byte;        // byte received from master
    logic        rw_flag;          // 0 = write, 1 = read
    logic        write_is_ptr;    // next received byte is the pointer
    logic [7:0]  pointer;         // register pointer (0‑255)

    // internal read/write registers 0‑3
    logic [7:0]  reg0, reg1, reg2, reg3;

    // master ACK after a transmitted byte (0 = ACK, 1 = NACK)
    logic master_ack;

    // SDA driver (0 = release/high, 1 = pull low)
    logic drive_low;  // when 1 we pull the line low

    // ------------------------------------------------------------
    // Helper function: data for a given pointer (read)
    // ------------------------------------------------------------
    function automatic logic [7:0] read_data (input logic [7:0] ptr);
        case (ptr)
            8'h00:   read_data = reg0;
            8'h01:   read_data = reg1;
            8'h02:   read_data = reg2;
            8'h03:   read_data = reg3;
            8'h04:   read_data = reg4_i;
            8'h05:   read_data = reg5_i;
            8'h06:   read_data = reg6_i;
            8'h07:   read_data = reg7_i;
            default: read_data = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Sequential state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            bit_cnt        <= 3'd0;
            addr_shift     <= 8'd0;
            data_shift     <= 8'd0;
            recv_byte      <= 8'd0;
            rw_flag        <= 1'b0;
            write_is_ptr  <= 1'b0;
            pointer        <= 8'd0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
            drive_low      <= 1'b0;
        end else begin
            // Default: release line
            drive_low <= 1'b0;

            // START condition (SDA falls while SCL high)
            if (sda_fall && filtered_scl) begin
                state         <= S_ADDR;
                bit_cnt       <= 3'd0;
                addr_shift    <= 8'd0;
                write_is_ptr <= 1'b1;   // first data byte after address is the pointer
            end
            // STOP condition (SDA rises while SCL high)
            else if (sda_rise && filtered_scl) begin
                state <= S_IDLE;
            end
            else begin
                case (state)
                    S_IDLE: begin
                        // stay idle waiting for START
                    end
                    // ------------------- ADDRESS RECEIVE -------------------
                    S_ADDR: begin
                        if (scl_rise) begin
                            logic [7:0] new_shift = {addr_shift[6:0], filtered_sda};
                            addr_shift <= new_shift;
                            bit_cnt    <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // Full address byte received
                                if (new_shift[7:1] == 7'h3C) begin
                                    rw_flag <= new_shift[0]; // R/W bit
                                    state   <= S_ACK_ADDR;
                                end else begin
                                    state <= S_IGNORE;
                                end
                                bit_cnt <= 3'd0;
                            end
                        end
                    end
                    // ------------------- ACK TO MASTER -------------------
                    S_ACK_ADDR: begin
                        // Drive low during ACK while SCL low
                        if (!filtered_scl) drive_low <= 1'b1;
                        // After ACK bit sampled (rising edge) move on
                        if (scl_rise) begin
                            if (rw_flag) begin
                                // READ transfer – load first byte to transmit
                                data_shift <= read_data(pointer);
                                bit_cnt    <= 3'd0;
                                state      <= S_READ;
                            end else begin
                                // WRITE transfer – expect data bytes
                                state <= S_WRITE;
                                bit_cnt <= 3'd0;
                            end
                        end
                    end
                    // ------------------- WRITE RECEIVE -------------------
                    S_WRITE: begin
                        if (scl_rise) begin
                            logic [7:0] new_shift = {recv_byte[6:0], filtered_sda};
                            recv_byte <= new_shift;
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                state <= S_ACK_WRITE;
                            end
                        end
                    end
                    S_ACK_WRITE: begin
                        // Pull low for ACK while SCL low
                        if (!filtered_scl) drive_low <= 1'b1;
                        if (scl_rise) begin
                            // Process the received byte
                            if (write_is_ptr) begin
                                pointer       <= recv_byte;
                                write_is_ptr  <= 1'b0;
                            end else begin
                                // Write to registers 0‑3 when pointer selects them
                                case (pointer)
                                    8'h00: reg0 <= recv_byte;
                                    8'h01: reg1 <= recv_byte;
                                    8'h02: reg2 <= recv_byte;
                                    8'h03: reg3 <= recv_byte;
                                    default: ; // ignore writes to RO registers
                                endcase
                                pointer <= pointer + 8'd1;
                            end
                            // Ready for next byte
                            state   <= S_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------- READ TRANSMIT -------------------
                    S_READ: begin
                        if (scl_fall) begin
                            // Drive the current MSB (bit7) onto the bus
                            drive_low <= ~data_shift[7]; // 0 → release, 1 → pull low
                            // Shift left for next bit
                            data_shift <= {data_shift[6:0], 1'b0};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // After the 8th bit, expect ACK from master
                                state <= S_WAIT_MASTER_ACK;
                            end
                        end
                    end
                    S_WAIT_MASTER_ACK: begin
                        // Release line during master‑ACK bit
                        drive_low <= 1'b0;
                        if (scl_rise) begin
                            master_ack <= filtered_sda; // 0 = ACK, 1 = NACK
                            if (!filtered_sda) begin
                                // Master ACKed → next byte
                                pointer    <= pointer + 8'd1;
                                data_shift <= read_data(pointer + 8'd1);
                                bit_cnt    <= 3'd0;
                                state      <= S_READ;
                            end else begin
                                // Master NACK – end of transfer
                                state <= S_IDLE;
                            end
                        end
                    end
                    // ------------------- IGNORE UNADDRESSED -------------------
                    S_IGNORE: begin
                        // Do nothing, just wait for STOP or a repeated START
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign sda_o   = drive_low ? 1'b0 : 1'b1;   // open‑drain behaviour
    assign reg0_o  = reg0;
    assign reg1_o  = reg1;
    assign reg2_o  = reg2;
    assign reg3_o  = reg3;

endmodule
