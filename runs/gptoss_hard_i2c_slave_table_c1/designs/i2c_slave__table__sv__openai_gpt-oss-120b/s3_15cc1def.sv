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
    // Glitch‑filtered and synchronized SCL / SDA
    // --------------------------------------------------------------------
    logic scl_s0, scl_s1, scl_s2;
    logic sda_s0, sda_s1, sda_s2;

    always_ff @(posedge clk) begin
        scl_s0 <= scl;
        scl_s1 <= scl_s0;
        scl_s2 <= scl_s1;

        sda_s0 <= sda_i;
        sda_s1 <= sda_s0;
        sda_s2 <= sda_s1;
    end

    // 3‑sample majority filter (removes pulses ≤4 clk cycles)
    logic scl_filt, sda_filt;
    assign scl_filt = (scl_s0 & scl_s1) | (scl_s1 & scl_s2) | (scl_s0 & scl_s2);
    assign sda_filt = (sda_s0 & sda_s1) | (sda_s1 & sda_s2) | (sda_s0 & sda_s2);

    // Edge detection (after filtering)
    logic scl_filt_d;
    logic scl_rising, scl_falling;
    always_ff @(posedge clk) begin
        scl_filt_d <= scl_filt;
    end
    assign scl_rising  = (~scl_filt_d) & scl_filt;
    assign scl_falling = scl_filt & (~scl_filt_d);

    // --------------------------------------------------------------------
    // I2C start / stop detection
    // --------------------------------------------------------------------
    logic start_cond, stop_cond;
    logic sda_filt_d;
    always_ff @(posedge clk) begin
        sda_filt_d <= sda_filt;
    end
    assign start_cond = (sda_filt_d & ~sda_filt) & scl_filt;   // falling while SCL high
    assign stop_cond  = (~sda_filt_d & sda_filt) & scl_filt;   // rising while SCL high

    // --------------------------------------------------------------------
    // Registers 0‑3 (read/write)
    // --------------------------------------------------------------------
    logic [7:0] reg0, reg1, reg2, reg3;
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // --------------------------------------------------------------------
    // Pointer and address handling
    // --------------------------------------------------------------------
    logic [7:0] ptr;
    logic       dir_write;   // 0 = master write, 1 = master read
    logic       addr_match;

    // --------------------------------------------------------------------
    // Shift registers and counters
    // --------------------------------------------------------------------
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;
    logic [2:0] bit_cnt;          // 0‑7 for data bits, 8 = ACK bit
    logic       busy;             // indicates a transfer in progress

    // --------------------------------------------------------------------
    // State machine definition
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receiving address byte
        S_ACK_ADDR,      // ACK address
        S_WR_PTR,        // receive pointer byte (write direction)
        S_ACK_WR_PTR,    // ACK pointer
        S_WR_DATA,       // receive data byte (write direction)
        S_ACK_WR_DATA,   // ACK data
        S_RD_PREP,       // prepare first read byte
        S_RD_DATA,       // transmit data bits
        S_RD_ACK,        // receive ACK/NACK from master
        S_WAIT_STOP      // waiting for stop or repeated start
    } state_t;

    state_t state, next_state;

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    // --------------------------------------------------------------------
    always_comb begin
        // default stay in current state
        next_state = state;
        case (state)
            S_IDLE: begin
                if (start_cond)               next_state = S_ADDR;
            end
            S_ADDR: begin
                if (bit_cnt == 3'd7 && scl_rising) // last bit received
                    next_state = S_ACK_ADDR;
                else if (stop_cond)
                    next_state = S_IDLE;
            end
            S_ACK_ADDR: begin
                // after ACK bit (scl falling after the 9th pulse)
                if (scl_falling) begin
                    if (addr_match) begin
                        if (dir_write) begin
                            next_state = S_WR_PTR;
                        end else begin
                            next_state = S_RD_PREP;
                        end
                    end else begin
                        next_state = S_WAIT_STOP;
                    end
                end
                if (start_cond) next_state = S_ADDR; // repeated start
            end
            S_WR_PTR: begin
                if (bit_cnt == 3'd7 && scl_rising) // received pointer byte
                    next_state = S_ACK_WR_PTR;
                else if (stop_cond)
                    next_state = S_IDLE;
            end
            S_ACK_WR_PTR: begin
                if (scl_falling) next_state = S_WR_DATA;
                if (start_cond) next_state = S_ADDR;
            end
            S_WR_DATA: begin
                if (bit_cnt == 3'd7 && scl_rising) // received data byte
                    next_state = S_ACK_WR_DATA;
                else if (stop_cond)
                    next_state = S_IDLE;
            end
            S_ACK_WR_DATA: begin
                if (scl_falling) next_state = S_WR_DATA; // continue writing more bytes
                if (start_cond)   next_state = S_ADDR;
            end
            S_RD_PREP: begin
                // load first byte to transmit
                if (scl_falling) next_state = S_RD_DATA;
                if (start_cond)  next_state = S_ADDR;
            end
            S_RD_DATA: begin
                if (bit_cnt == 3'd7 && scl_rising) // last data bit transmitted
                    next_state = S_RD_ACK;
                else if (stop_cond)
                    next_state = S_IDLE;
            end
            S_RD_ACK: begin
                // master acknowledges during this 9th clock pulse
                if (scl_rising) begin
                    if (sda_filt == 1'b0) // ACK (master pulls low)
                        next_state = S_RD_PREP; // send next byte
                    else
                        next_state = S_WAIT_STOP; // NACK -> stop condition expected
                end
                if (start_cond) next_state = S_ADDR;
            end
            S_WAIT_STOP: begin
                if (stop_cond) next_state = S_IDLE;
                if (start_cond) next_state = S_ADDR;
            end
            default: next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential block: state register, counters, shift registers, registers
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            sda_o       <= 1'b1;
            bit_cnt     <= 3'd0;
            rx_shift    <= 8'd0;
            tx_shift    <= 8'd0;
            ptr         <= 8'd0;
            dir_write   <= 1'b0;
            addr_match  <= 1'b0;
            reg0        <= 8'd0;
            reg1        <= 8'd0;
            reg2        <= 8'd0;
            reg3        <= 8'd0;
        end else begin
            state <= next_state;

            // ------------------------------------------------------------
            // Global start condition handling (reset of bit counter etc.)
            // ------------------------------------------------------------
            if (start_cond) begin
                sda_o   <= 1'b1;          // release line immediately
                bit_cnt <= 3'd0;
                // pointer is NOT reset (Rule R9)
            end

            // ------------------------------------------------------------
            // Bit counter handling (counts bits of the current byte)
            // ------------------------------------------------------------
            if (state == S_ADDR || state == S_WR_PTR || state == S_WR_DATA) begin
                if (scl_rising) begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end else if (state == S_RD_DATA) begin
                if (scl_rising) begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end else begin
                bit_cnt <= 3'd0;
            end

            // ------------------------------------------------------------
            // Receiving bits (shift in)
            // ------------------------------------------------------------
            if ((state == S_ADDR) || (state == S_WR_PTR) || (state == S_WR_DATA)) begin
                if (scl_rising) begin
                    rx_shift <= {rx_shift[6:0], sda_filt};
                end
            end

            // ------------------------------------------------------------
            // ACK handling (drive sda_o low during ACK pulse)
            // ------------------------------------------------------------
            if (state == S_ACK_ADDR) begin
                // determine address match and direction on the fly
                addr_match <= (rx_shift[7:1] == 7'h3C);
                dir_write  <= ~rx_shift[0]; // 0 = write, 1 = read -> invert for convenience
                sda_o      <= (rx_shift[7:1] == 7'h3C) ? 1'b0 : 1'b1; // ACK if matched
            end else if (state == S_ACK_WR_PTR) begin
                sda_o <= 1'b0; // always ACK pointer byte
            end else if (state == S_ACK_WR_DATA) begin
                sda_o <= 1'b0; // always ACK data byte
            end else if (state == S_RD_PREP) begin
                // load byte to transmit according to current pointer
                case (ptr)
                    8'h00: tx_shift <= reg0;
                    8'h01: tx_shift <= reg1;
                    8'h02: tx_shift <= reg2;
                    8'h03: tx_shift <= reg3;
                    8'h04: tx_shift <= reg4_i;
                    8'h05: tx_shift <= reg5_i;
                    8'h06: tx_shift <= reg6_i;
                    8'h07: tx_shift <= reg7_i;
                    default: tx_shift <= 8'h00;
                endcase
                sda_o <= tx_shift[7]; // MSB first, drive before first SCL rising
            end else if (state == S_RD_DATA) begin
                // drive next data bit on each falling edge of SCL
                if (scl_falling && bit_cnt < 3'd8) begin
                    sda_o <= tx_shift[7 - bit_cnt];
                end
                // after last bit, release for ACK phase
                if (scl_falling && bit_cnt == 3'd8) begin
                    sda_o <= 1'b1; // release line for master ACK bit
                end
            end else if (state == S_RD_ACK) begin
                // keep line released during master ACK bit
                sda_o <= 1'b1;
            end else if (state == S_WAIT_STOP) begin
                sda_o <= 1'b1;
            end else if (state == S_IDLE) begin
                sda_o <= 1'b1;
            end

            // ------------------------------------------------------------
            // Pointer update and write to internal registers
            // ------------------------------------------------------------
            if (state == S_ACK_WR_PTR) begin
                if (scl_falling) begin
                    ptr <= rx_shift; // set pointer to received byte
                end
            end else if (state == S_ACK_WR_DATA) begin
                if (scl_falling) begin
                    // Write received data byte to the register addressed by current pointer
                    case (ptr)
                        8'h00: reg0 <= rx_shift;
                        8'h01: reg1 <= rx_shift;
                        8'h02: reg2 <= rx_shift;
                        8'h03: reg3 <= rx_shift;
                        default: ; // writes to read‑only or undefined addresses are ignored
                    endcase
                    ptr <= ptr + 8'd1; // wrap automatically
                end
            end else if (state == S_RD_ACK) begin
                if (scl_rising) begin
                    // Master ACK/NACK already sampled in next_state logic;
                    // Increment pointer after a successful ACK (handled in next_state)
                    if (sda_filt == 1'b0) begin
                        ptr <= ptr + 8'd1; // next address for subsequent byte
                    end
                end
            end
        end
    end

endmodule
