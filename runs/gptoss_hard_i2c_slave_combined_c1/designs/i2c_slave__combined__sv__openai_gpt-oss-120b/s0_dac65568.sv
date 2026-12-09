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
    // 1. Glitch‑filter (debounce) for async inputs: scl and sda_i
    // ------------------------------------------------------------
    logic scl_filt, sda_filt;                 // filtered versions
    logic [2:0] scl_cnt, sda_cnt;             // counters for filtering

    // synchronous reset of filter registers
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt   <= 1'b1;
            sda_filt   <= 1'b1;
            scl_cnt    <= 3'd0;
            sda_cnt    <= 3'd0;
        end else begin
            // ----- SCL filter -----
            if (scl == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == 3'd4) begin
                    scl_filt <= scl;
                    scl_cnt  <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end
            // ----- SDA filter -----
            if (sda_i == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == 3'd4) begin
                    sda_filt <= sda_i;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection on filtered signals
    // ------------------------------------------------------------
    logic scl_prev, sda_prev;
    logic scl_rising, scl_falling;
    logic start_cond, stop_cond;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_filt;
            sda_prev <= sda_filt;
        end
    end

    assign scl_rising = (scl_filt == 1'b1) && (scl_prev == 1'b0);
    assign scl_falling = (scl_filt == 1'b0) && (scl_prev == 1'b1);

    assign start_cond = (scl_filt == 1'b1) && (sda_prev == 1'b1) && (sda_filt == 1'b0);
    assign stop_cond  = (scl_filt == 1'b1) && (sda_prev == 1'b0) && (sda_filt == 1'b1);

    // ------------------------------------------------------------
    // 3. Internal registers and state machine definition
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        SM_IDLE,
        SM_ADDR,                // receiving address byte
        SM_ACK_ADDR_LOW,        // drive ACK low (start of ACK pulse)
        SM_ACK_ADDR_RELEASE,    // release after ACK pulse
        SM_WRITE_PTR,           // receive pointer byte (write direction)
        SM_ACK_PTR_LOW,
        SM_ACK_PTR_RELEASE,
        SM_WRITE_DATA,          // receive data bytes (write direction)
        SM_ACK_DATA_LOW,
        SM_ACK_DATA_RELEASE,
        SM_READ_DATA,           // transmit data byte (read direction)
        SM_WAIT_MASTER_ACK,     // master ACK/NACK after a transmitted byte
        SM_IGNORE               // address mismatch, ignore until next START
    } state_t;

    state_t      state, next_state;
    logic [7:0] shift_reg;          // holds incoming/outgoing byte
    logic [2:0] bit_cnt;            // 0..7 index within a byte
    logic       rw_dir;             // 0=write, 1=read (from address byte)
    logic       addressed;          // 1 if device address matched
    logic [7:0] ptr_reg;            // register pointer
    logic       sda_o_reg;          // registered output driver

    // ------------------------------------------------------------
    // 4. Combinational load of data to be transmitted (read direction)
    // ------------------------------------------------------------
    function automatic logic [7:0] read_data (input logic [7:0] addr);
        case (addr)
            8'h00:   read_data = reg0_o;
            8'h01:   read_data = reg1_o;
            8'h02:   read_data = reg2_o;
            8'h03:   read_data = reg3_o;
            8'h04:   read_data = reg4_i;
            8'h05:   read_data = reg5_i;
            8'h06:   read_data = reg6_i;
            8'h07:   read_data = reg7_i;
            default: read_data = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // 5. Main sequential block
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // ----- reset -----
            state        <= SM_IDLE;
            sda_o_reg    <= 1'b1;          // release bus
            ptr_reg      <= 8'h00;
            shift_reg    <= 8'h00;
            bit_cnt      <= 3'd0;
            rw_dir       <= 1'b0;
            addressed    <= 1'b0;
            // registers reg0‑reg3 retain undefined value (as required)
        end else begin
            // ----- START / STOP handling (highest priority) -----
            if (start_cond) begin
                state        <= SM_ADDR;
                bit_cnt      <= 3'd0;
                shift_reg    <= 8'h00;
                sda_o_reg    <= 1'b1;        // release before ACK
            end else if (stop_cond) begin
                state        <= SM_IDLE;
                sda_o_reg    <= 1'b1;        // release line
            end else begin
                // ----- state machine -----
                case (state)
                    SM_IDLE: begin
                        sda_o_reg <= 1'b1;
                        // stay idle until a START is detected (handled above)
                    end
                    // ------------------------------------------------
                    //  ADDRESS BYTE RECEIPT
                    // ------------------------------------------------
                    SM_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // full address byte received
                                state    <= SM_ACK_ADDR_LOW;
                            end
                        end
                    end
                    SM_ACK_ADDR_LOW: begin
                        // drive ACK low at the beginning of the 9th clock pulse
                        if (scl_falling) begin
                            // evaluate address match
                            if (shift_reg[7:1] == 7'h3C) begin
                                addressed <= 1'b1;
                                rw_dir    <= shift_reg[0];
                                sda_o_reg <= 1'b0;    // ACK
                            end else begin
                                addressed <= 1'b0;
                                rw_dir    <= 1'b0;
                                sda_o_reg <= 1'b1;    // NACK (line released)
                            end
                            state <= SM_ACK_ADDR_RELEASE;
                        end
                    end
                    SM_ACK_ADDR_RELEASE: begin
                        // wait for the ACK bit to finish (SCL high then low)
                        if (scl_rising) begin
                            // keep ACK low while SCL stays high – nothing to do
                        end
                        if (scl_falling) begin
                            sda_o_reg <= 1'b1;        // release after ACK pulse
                            // decide next state based on address outcome
                            if (addressed) begin
                                if (rw_dir == 1'b0) begin
                                    // write direction – expect pointer byte
                                    state   <= SM_WRITE_PTR;
                                end else begin
                                    // read direction – load first data byte
                                    shift_reg <= read_data(ptr_reg);
                                    bit_cnt   <= 3'd0;
                                    state     <= SM_READ_DATA;
                                end
                            end else begin
                                // address mismatch – ignore until next START
                                state <= SM_IGNORE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    //  WRITE – POINTER BYTE
                    // ------------------------------------------------
                    SM_WRITE_PTR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                state <= SM_ACK_PTR_LOW;
                            end
                        end
                    end
                    SM_ACK_PTR_LOW: begin
                        if (scl_falling) begin
                            sda_o_reg <= 1'b0;        // ACK low
                            ptr_reg   <= shift_reg;   // store new pointer
                            state     <= SM_ACK_PTR_RELEASE;
                        end
                    end
                    SM_ACK_PTR_RELEASE: begin
                        if (scl_falling) begin
                            sda_o_reg <= 1'b1;        // release after ACK pulse
                            state     <= SM_WRITE_DATA;
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'h00;
                        end
                    end
                    // ------------------------------------------------
                    //  WRITE – DATA BYTES
                    // ------------------------------------------------
                    SM_WRITE_DATA: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                state <= SM_ACK_DATA_LOW;
                            end
                        end
                    end
                    SM_ACK_DATA_LOW: begin
                        if (scl_falling) begin
                            sda_o_reg <= 1'b0;        // ACK low
                            // write to register 0‑3 if applicable
                            case (ptr_reg)
                                8'h00: reg0_o <= shift_reg;
                                8'h01: reg1_o <= shift_reg;
                                8'h02: reg2_o <= shift_reg;
                                8'h03: reg3_o <= shift_reg;
                                default: ;               // read‑only or undefined – ignore
                            endcase
                            // advance pointer (wrap automatically)
                            ptr_reg <= ptr_reg + 8'h01;
                            state   <= SM_ACK_DATA_RELEASE;
                        end
                    end
                    SM_ACK_DATA_RELEASE: begin
                        if (scl_falling) begin
                            sda_o_reg <= 1'b1;        // release after ACK pulse
                            // prepare for next data byte
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'h00;
                            state     <= SM_WRITE_DATA;
                        end
                    end
                    // ------------------------------------------------
                    //  READ – TRANSMIT BYTE
                    // ------------------------------------------------
                    SM_READ_DATA: begin
                        // drive data bits on falling edge of SCL
                        if (scl_falling) begin
                            sda_o_reg <= shift_reg[7-bit_cnt] ? 1'b1 : 1'b0;
                            if (bit_cnt == 3'd7) begin
                                // last bit sent – next is master ACK/NACK
                                state   <= SM_WAIT_MASTER_ACK;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end
                    SM_WAIT_MASTER_ACK: begin
                        // during the ACK clock pulse we must release the line
                        if (scl_falling) begin
                            sda_o_reg <= 1'b1;        // release for master's ACK
                        end
                        if (scl_rising) begin
                            // sample master's ACK (0 = ACK, 1 = NACK)
                            if (sda_filt == 1'b0) begin
                                // master ACKed – advance pointer and send next byte
                                ptr_reg   <= ptr_reg + 8'h01;
                                shift_reg <= read_data(ptr_reg + 8'h01);
                                bit_cnt   <= 3'd0;
                                state     <= SM_READ_DATA;
                            end else begin
                                // master NACK – stop sending
                                state <= SM_IDLE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    //  IGNORE – address mismatch
                    // ------------------------------------------------
                    SM_IGNORE: begin
                        sda_o_reg <= 1'b1;            // keep line released
                        // stay here until a new START (handled at top of block)
                    end
                    default: begin
                        state <= SM_IDLE;
                        sda_o_reg <= 1'b1;
                    end
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // 6. Output assignment
    // ------------------------------------------------------------
    assign sda_o = sda_o_reg;

endmodule
