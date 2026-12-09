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
    // 1. Glitch‑filtered SCL and SDA (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {SCL_STATE_LOW, SCL_STATE_HIGH} scl_state_t;
    typedef enum logic [1:0] {SDA_STATE_LOW, SDA_STATE_HIGH} sda_state_t;

    logic          scl_raw_sync0, scl_raw_sync1;
    logic          sda_raw_sync0, sda_raw_sync1;

    // simple 2‑stage synchronizer
    always_ff @(posedge clk) begin
        scl_raw_sync0 <= scl;
        scl_raw_sync1 <= scl_raw_sync0;
        sda_raw_sync0 <= sda_i;
        sda_raw_sync1 <= sda_raw_sync0;
    end

    // debouncer – stable only after 5 consecutive identical samples
    logic          scl_stable, scl_last, scl_prev_stable;
    logic  [2:0]   scl_cnt;
    logic          sda_stable, sda_last, sda_prev_stable;
    logic  [2:0]   sda_cnt;

    // SCL debouncer
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_last        <= 1'b1;
            scl_cnt         <= 3'd0;
            scl_stable      <= 1'b1;
            scl_prev_stable <= 1'b1;
        end else begin
            if (scl_raw_sync1 != scl_last) begin
                scl_last <= scl_raw_sync1;
                scl_cnt  <= 3'd0;
            end else begin
                if (scl_cnt != 3'd7) scl_cnt <= scl_cnt + 1;
                if (scl_cnt == 3'd4) begin
                    scl_prev_stable <= scl_stable;
                    scl_stable      <= scl_last;
                end
            end
        end
    end

    // SDA debouncer
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_last        <= 1'b1;
            sda_cnt         <= 3'd0;
            sda_stable      <= 1'b1;
            sda_prev_stable <= 1'b1;
        end else begin
            if (sda_raw_sync1 != sda_last) begin
                sda_last <= sda_raw_sync1;
                sda_cnt  <= 3'd0;
            end else begin
                if (sda_cnt != 3'd7) sda_cnt <= sda_cnt + 1;
                if (sda_cnt == 3'd4) begin
                    sda_prev_stable <= sda_stable;
                    sda_stable      <= sda_last;
                end
            end
        end
    end

    // Edge detection on filtered signals
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    assign scl_rise = ( scl_stable == 1'b1 && scl_prev_stable == 1'b0 );
    assign scl_fall = ( scl_stable == 1'b0 && scl_prev_stable == 1'b1 );
    assign sda_rise = ( sda_stable == 1'b1 && sda_prev_stable == 1'b0 );
    assign sda_fall = ( sda_stable == 1'b0 && sda_prev_stable == 1'b1 );

    // START = SDA falling while SCL high, STOP = SDA rising while SCL high
    logic start_cond, stop_cond;
    assign start_cond = ( scl_stable == 1'b1 && sda_fall );
    assign stop_cond  = ( scl_stable == 1'b1 && sda_rise );

    // ------------------------------------------------------------
    // 2. Registers and pointer
    // ------------------------------------------------------------
    logic [7:0] pointer;
    logic [7:0] reg0, reg1, reg2, reg3;

    // Outputs
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // ------------------------------------------------------------
    // 3. State machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WRITE_PTR,
        S_ACK_PTR,
        S_WRITE_DATA,
        S_ACK_DATA,
        S_READ_SEND,
        S_READ_ACK_WAIT,
        S_IGNORE
    } state_t;

    state_t state, next_state;

    // Helper registers
    logic [7:0] shift_reg;           // stores received byte
    logic [2:0] bit_cnt;            // 7..0
    logic       rw_dir;             // 0 = write, 1 = read
    logic       master_ack;         // sampled during read ACK bit
    logic [7:0] tx_byte;            // byte to be transmitted
    logic       tx_active;          // flag: we are currently sending a byte
    logic       first_data_after_addr; // true after pointer byte received

    // ----------------------------------------------------------------
    // Functions to read/write registers (internal implementation)
    // ----------------------------------------------------------------
    function automatic logic [7:0] read_reg (input logic [7:0] addr);
        case (addr[7:0])
            8'h00: read_reg = reg0;
            8'h01: read_reg = reg1;
            8'h02: read_reg = reg2;
            8'h03: read_reg = reg3;
            8'h04: read_reg = reg4_i;
            8'h05: read_reg = reg5_i;
            8'h06: read_reg = reg6_i;
            8'h07: read_reg = reg7_i;
            default: read_reg = 8'h00;
        endcase
    endfunction

    function automatic void write_reg (input logic [7:0] addr, input logic [7:0] data);
        case (addr[7:0])
            8'h00: reg0 <= data;
            8'h01: reg1 <= data;
            8'h02: reg2 <= data;
            8'h03: reg3 <= data;
            default: ; // other addresses are ignored
        endcase
    endfunction

    // ----------------------------------------------------------------
    // Sequential logic: state transitions, counters, data handling
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state                <= S_IDLE;
            sda_o                <= 1'b1;
            pointer              <= 8'h00;
            reg0                 <= 8'h00;
            reg1                 <= 8'h00;
            reg2                 <= 8'h00;
            reg3                 <= 8'h00;
            shift_reg            <= 8'h00;
            bit_cnt              <= 3'd7;
            rw_dir               <= 1'b0;
            first_data_after_addr<= 1'b0;
            tx_byte              <= 8'h00;
            tx_active            <= 1'b0;
            master_ack           <= 1'b0;
        end else begin
            // Detect START/STOP at any moment – they have priority
            if (start_cond) begin
                // abort current transaction, start new address reception
                state                <= S_ADDR;
                bit_cnt              <= 3'd7;
                shift_reg            <= 8'h00;
                sda_o                <= 1'b1; // release line before ACK phase
                first_data_after_addr<= 1'b0;
            end else if (stop_cond) begin
                // End of transaction
                state <= S_IDLE;
                sda_o <= 1'b1; // release the line
            end else begin
                // Normal state machine progression
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1; // keep line released
                        // stay idle until START is seen (handled above)
                    end
                    // ----------------------------------------------------
                    S_ADDR: begin
                        // Receive address byte, bit by bit on SCL rising edge
                        if (scl_rise) begin
                            shift_reg[bit_cnt] <= sda_stable;
                            if (bit_cnt == 0) begin
                                // address byte complete
                                if (shift_reg[7:1] == 7'h3C) begin
                                    rw_dir   <= shift_reg[0];
                                    state    <= S_ACK_ADDR;
                                end else begin
                                    state    <= S_IGNORE; // not our address
                                end
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_ADDR: begin
                        // Drive ACK (pull SDA low) during the 9th clock low period
                        if (scl_fall) sda_o <= 1'b0; // ACK low
                        if (scl_rise) begin
                            sda_o <= 1'b1;            // release after ACK
                            if (rw_dir == 1'b0) begin // write direction
                                state    <= S_WRITE_PTR;
                            end else begin            // read direction
                                tx_byte  <= read_reg(pointer);
                                bit_cnt  <= 3'd7;
                                tx_active<= 1'b1;
                                state    <= S_READ_SEND;
                            end
                            // prepare for next bits
                            bit_cnt <= 3'd7;
                            shift_reg <= 8'h00;
                        end
                    end
                    // ----------------------------------------------------
                    S_WRITE_PTR: begin
                        // Receive pointer byte
                        if (scl_rise) begin
                            shift_reg[bit_cnt] <= sda_stable;
                            if (bit_cnt == 0) begin
                                pointer <= shift_reg;
                                state   <= S_ACK_PTR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_PTR: begin
                        // ACK after pointer byte
                        if (scl_fall) sda_o <= 1'b0;
                        if (scl_rise) begin
                            sda_o <= 1'b1;
                            // after pointer, next bytes are data
                            first_data_after_addr <= 1'b1;
                            state    <= S_WRITE_DATA;
                            bit_cnt  <= 3'd7;
                            shift_reg<= 8'h00;
                        end
                    end
                    // ----------------------------------------------------
                    S_WRITE_DATA: begin
                        // Receive data bytes, write to registers (if applicable)
                        if (scl_rise) begin
                            shift_reg[bit_cnt] <= sda_stable;
                            if (bit_cnt == 0) begin
                                // complete byte received
                                write_reg(pointer, shift_reg);
                                pointer <= pointer + 8'h01;
                                state   <= S_ACK_DATA;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_DATA: begin
                        // ACK after each data byte
                        if (scl_fall) sda_o <= 1'b0;
                        if (scl_rise) begin
                            sda_o <= 1'b1;
                            // stay in write mode awaiting more data bytes
                            state   <= S_WRITE_DATA;
                            bit_cnt <= 3'd7;
                            shift_reg<= 8'h00;
                        end
                    end
                    // ----------------------------------------------------
                    S_READ_SEND: begin
                        // Transmit a byte to master, MSB first.
                        // Drive the next data bit during SCL low.
                        if (scl_fall) begin
                            // open‑drain: 1 = release line, 0 = pull low
                            sda_o <= tx_byte[bit_cnt] ? 1'b1 : 1'b0;
                        end
                        if (scl_rise) begin
                            if (bit_cnt == 0) begin
                                // All bits sent, now release line for ACK bit
                                sda_o <= 1'b1; // release during master ACK pulse
                                state <= S_READ_ACK_WAIT;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                    end
                    // ----------------------------------------------------
                    S_READ_ACK_WAIT: begin
                        // Sample master's ACK (low = ACK) on SCL rising edge of the 9th pulse
                        if (scl_rise) begin
                            master_ack <= (sda_stable == 1'b0);
                        end
                        if (scl_fall) begin
                            if (master_ack) begin
                                // Master wants more data
                                tx_byte <= read_reg(pointer);
                                pointer <= pointer + 8'h01;
                                bit_cnt <= 3'd7;
                                state   <= S_READ_SEND;
                            end else begin
                                // Master NACK – go idle until next START
                                state   <= S_IDLE;
                                sda_o   <= 1'b1; // ensure line released
                            end
                        end
                    end
                    // ----------------------------------------------------
                    S_IGNORE: begin
                        // Device not addressed – keep line released, wait for START
                        sda_o <= 1'b1;
                        // Remain here unless a START appears (handled at top)
                    end
                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
