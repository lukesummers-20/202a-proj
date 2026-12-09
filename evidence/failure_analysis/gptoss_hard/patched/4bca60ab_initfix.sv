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
    // ----------------------------------------------------------------
    // Glitch filter: rejects pulses ≤ 4 clk cycles (needs 5 stable cycles)
    // ----------------------------------------------------------------
    parameter FILTER_CYCLES = 5;

    // generic filter
    function automatic logic filter_update(
        input logic  prev_out,
        input logic  [FILTER_CYCLES-1:0] shift
    );
        if (&shift)       filter_update = 1'b1;
        else if (~|shift) filter_update = 1'b0;
        else              filter_update = prev_out;
    endfunction

    // -------------------------------------------------
    // Filtered SCL and SDA (stable after 5 cycles)
    // -------------------------------------------------
    logic [FILTER_CYCLES-1:0] scl_shift;
    logic [FILTER_CYCLES-1:0] sda_shift;
    logic                     scl_f,   sda_f;      // filtered levels
    logic                     scl_f_prev, sda_f_prev; // one‑cycle delayed

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_shift <= {FILTER_CYCLES{1'b1}}; // bus idle high
            sda_shift <= {FILTER_CYCLES{1'b1}};
            scl_f     <= 1'b1;
            sda_f     <= 1'b1;
            scl_f_prev<= 1'b1;
            sda_f_prev<= 1'b1;
        end else begin
            // shift registers
            scl_shift <= {scl_shift[FILTER_CYCLES-2:0], scl};
            sda_shift <= {sda_shift[FILTER_CYCLES-2:0], sda_i};

            // update filtered outputs
            scl_f <= filter_update(scl_f, scl_shift);
            sda_f <= filter_update(sda_f, sda_shift);

            // delayed versions (for edge detection)
            scl_f_prev <= scl_f;
            sda_f_prev <= sda_f;
        end
    end

    // -------------------------------------------------
    // Edge detection on filtered signals
    // -------------------------------------------------
    logic scl_rising; assign scl_rising = scl_f && !scl_f_prev;
    logic scl_falling; assign scl_falling = !scl_f &&  scl_f_prev;
    logic sda_rising; assign sda_rising = sda_f && !sda_f_prev;
    logic sda_falling; assign sda_falling = !sda_f &&  sda_f_prev;

    // -------------------------------------------------
    // START / STOP detection
    // -------------------------------------------------
    logic start_cond; assign start_cond = scl_f && sda_falling; // SDA falls while SCL high
    logic stop_cond; assign stop_cond = scl_f && sda_rising;  // SDA rises while SCL high

    // -------------------------------------------------
    // State machine definition
    // -------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,
        SM_ADDR,          // receiving address byte
        SM_ACK_ADDR,     // acknowledge address
        SM_POINTER,      // receive pointer byte (write)
        SM_ACK_POINTER,
        SM_WRITE,        // receive data byte (write)
        SM_ACK_WRITE,
        SM_READ_DATA,    // transmit data byte (read)
        SM_WAIT_MASTER_ACK // master ACK/NACK after our data byte
    } state_t;

    state_t  cur_state, nxt_state;

    // -------------------------------------------------
    // Registers and helpers
    // -------------------------------------------------
    logic [7:0]    shift_reg;        // used for receiving and transmitting
    logic [2:0]    bit_cnt;          // 0..8 (8 = after last bit)
    logic          slave_ack;        // 1 = we will ACK address/pointer/data
    logic          dir_write;        // direction from address byte (0=write,1=read)
    logic [7:0]   ptr;              // register pointer
    logic [7:0]   reg0, reg1, reg2, reg3;
    logic          ack_phase_seen_rising; // helper in ack phases

    // read data selector
    function automatic logic [7:0] read_byte(input logic [7:0] address);
        case (address)
            8'h00:   read_byte = reg0;
            8'h01:   read_byte = reg1;
            8'h02:   read_byte = reg2;
            8'h03:   read_byte = reg3;
            8'h04:   read_byte = reg4_i;
            8'h05:   read_byte = reg5_i;
            8'h06:   read_byte = reg6_i;
            8'h07:   read_byte = reg7_i;
            default: read_byte = 8'h00;
        endcase
    endfunction

    // -------------------------------------------------
    // Sequential logic (state transitions, counters, registers)
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state           <= SM_IDLE;
            sda_o               <= 1'b1;            // release line
            shift_reg           <= 8'h00;
            bit_cnt             <= 3'd0;
            slave_ack           <= 1'b0;
            dir_write           <= 1'b0;
            ptr                 <= 8'h00;
            ack_phase_seen_rising <= 1'b0;
            // registers left unspecified (X) as per spec; optionally zero them
            reg0                <= 8'h00;
            reg1                <= 8'h00;
            reg2                <= 8'h00;
            reg3                <= 8'h00;
        end else begin
            // default next state
            nxt_state = cur_state;

            // -------------------------------------------------
            // START handling – it aborts current transfer
            // -------------------------------------------------
            if (start_cond) begin
                nxt_state = SM_ADDR;
                bit_cnt   = 3'd0;
                shift_reg = 8'h00;
                slave_ack = 1'b0;
                ack_phase_seen_rising = 1'b0;
            end else if (stop_cond) begin
                nxt_state = SM_IDLE;
                // line released already by output logic
            end else begin
                // -------------------------------------------------
                // State machine body
                // -------------------------------------------------
                case (cur_state)
                    SM_IDLE: begin
                        // wait for start (handled above)
                    end

                    SM_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_f};
                            bit_cnt   <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin   // received 8th bit
                                // address byte captured in shift_reg after shift
                                // (now shift_reg holds the full byte)
                                if (shift_reg[7:1] == 7'h3C) begin
                                    slave_ack  <= 1'b1;
                                    dir_write  <= shift_reg[0];
                                end else begin
                                    slave_ack  <= 1'b0;
                                end
                                nxt_state  <= SM_ACK_ADDR;
                                bit_cnt    <= 3'd0;
                                ack_phase_seen_rising <= 1'b0;
                            end
                        end
                    end

                    SM_ACK_ADDR: begin
                        // drive ACK (low) while scl low if we are to ACK
                        if (scl_rising) ack_phase_seen_rising <= 1'b1;
                        if (scl_falling && ack_phase_seen_rising) begin
                            // ACK pulse finished
                            ack_phase_seen_rising <= 1'b0;
                            if (slave_ack) begin
                                if (dir_write) begin
                                    // read transfer: load first data byte
                                    shift_reg <= read_byte(ptr);
                                    nxt_state <= SM_READ_DATA;
                                    bit_cnt   <= 3'd0;
                                end else begin
                                    // write transfer: expect pointer byte next
                                    nxt_state <= SM_POINTER;
                                    bit_cnt   <= 3'd0;
                                    shift_reg <= 8'h00;
                                end
                            end else begin
                                // not our address – ignore until next START
                                nxt_state <= SM_IDLE;
                            end
                        end
                    end

                    // -------------------------------------------------
                    // WRITE side – receive pointer byte
                    // -------------------------------------------------
                    SM_POINTER: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_f};
                            bit_cnt   <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                ptr       <= {shift_reg[6:0], sda_f}; // new pointer
                                nxt_state <= SM_ACK_POINTER;
                                bit_cnt   <= 3'd0;
                                ack_phase_seen_rising <= 1'b0;
                            end
                        end
                    end

                    SM_ACK_POINTER: begin
                        if (scl_rising) ack_phase_seen_rising <= 1'b1;
                        if (scl_falling && ack_phase_seen_rising) begin
                            ack_phase_seen_rising <= 1'b0;
                            // after ACK, expect data bytes
                            nxt_state <= SM_WRITE;
                        end
                    end

                    // -------------------------------------------------
                    // WRITE side – receive data bytes
                    // -------------------------------------------------
                    SM_WRITE: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_f};
                            bit_cnt   <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                // write to register if in 0..3
                                if (ptr[7:0] <= 8'h03) begin
                                    case (ptr[7:0])
                                        8'h00: reg0 <= {shift_reg[6:0], sda_f};
                                        8'h01: reg1 <= {shift_reg[6:0], sda_f};
                                        8'h02: reg2 <= {shift_reg[6:0], sda_f};
                                        8'h03: reg3 <= {shift_reg[6:0], sda_f};
                                    endcase
                                end
                                // pointer increment (wrap automatically)
                                ptr <= ptr + 8'h01;
                                nxt_state <= SM_ACK_WRITE;
                                bit_cnt   <= 3'd0;
                                ack_phase_seen_rising <= 1'b0;
                            end
                        end
                    end

                    SM_ACK_WRITE: begin
                        if (scl_rising) ack_phase_seen_rising <= 1'b1;
                        if (scl_falling && ack_phase_seen_rising) begin
                            ack_phase_seen_rising <= 1'b0;
                            // stay in WRITE to receive next byte (or wait for STOP/START)
                            nxt_state <= SM_WRITE;
                        end
                    end

                    // -------------------------------------------------
                    // READ side – transmit data byte
                    // -------------------------------------------------
                    SM_READ_DATA: begin
                        // drive data bit while SCL low
                        if (scl_falling) begin
                            // shift for next bit after the high period
                            if (bit_cnt < 3'd7) begin
                                shift_reg <= {shift_reg[6:0], 1'b0}; // push left
                            end
                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == 3'd7) begin
                                // last bit just transmitted, next is master's ACK
                                nxt_state <= SM_WAIT_MASTER_ACK;
                                ack_phase_seen_rising <= 1'b0;
                            end
                        end
                    end

                    SM_WAIT_MASTER_ACK: begin
                        // during this 9th pulse master drives SDA
                        if (scl_rising) begin
                            // master ACK/NACK sampled now (SDA stable during high)
                            // Master ACK = SDA low
                            if (sda_f == 1'b0) begin
                                // ACK – prepare next data byte
                                ptr       <= ptr + 8'h01;
                                shift_reg <= read_byte(ptr + 8'h01);
                                nxt_state <= SM_READ_DATA;
                                bit_cnt   <= 3'd0;
                            end else begin
                                // NACK – stop sending until next START
                                nxt_state <= SM_IDLE;
                            end
                        end
                    end

                    default: begin
                        nxt_state <= SM_IDLE;
                    end
                endcase
            end

            // Update state
            cur_state <= nxt_state;
        end
    end

    // -------------------------------------------------
    // Output driver for SDA (only changes when SCL low)
    // -------------------------------------------------
    always_comb begin
        // default release line
        sda_o = 1'b1;

        // we only drive during SCL low phases
        if (!scl_f) begin
            case (cur_state)
                SM_ACK_ADDR,
                SM_ACK_POINTER,
                SM_ACK_WRITE: begin
                    if (slave_ack) sda_o = 1'b0; // ACK low
                end

                SM_READ_DATA: begin
                    // transmit current MSB of shift_reg
                    sda_o = shift_reg[7];
                end

                default: sda_o = 1'b1;
            endcase
        end
    end

    // -------------------------------------------------
    // Register outputs
    // -------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

endmodule
