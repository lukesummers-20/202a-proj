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
    // Glitch‑filtered SCL and SDA
    // ------------------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

    logic scl_filtered, sda_filtered;
    logic scl_filt_prev, sda_filt_prev;
    logic [2:0] scl_cnt, sda_cnt;

    // Edge flags (generated after filtering)
    logic scl_rising_edge;
    logic scl_falling_edge;
    logic start_cond;
    logic stop_cond;

    // ------------------------------------------------------------
    // Synchronizer & filter
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // default idle levels
            scl_sync0      <= 1'b1;
            scl_sync1      <= 1'b1;
            sda_sync0      <= 1'b1;
            sda_sync1      <= 1'b1;
            scl_filtered   <= 1'b1;
            sda_filtered   <= 1'b1;
            scl_filt_prev  <= 1'b1;
            sda_filt_prev  <= 1'b1;
            scl_cnt        <= 3'd0;
            sda_cnt        <= 3'd0;
        end else begin
            // ----------------- 2‑stage synchronizer
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;

            // ----------------- SCL filter
            if (scl_sync1 != scl_filtered) begin
                scl_cnt <= 3'd1;
            end else if (scl_cnt < 3'd4) begin
                scl_cnt <= scl_cnt + 1;
            end
            if (scl_cnt == 3'd4) begin
                scl_filt_prev <= scl_filtered;
                scl_filtered  <= scl_sync1;
            end

            // ----------------- SDA filter
            if (sda_sync1 != sda_filtered) begin
                sda_cnt <= 3'd1;
            end else if (sda_cnt < 3'd4) begin
                sda_cnt <= sda_cnt + 1;
            end
            if (sda_cnt == 3'd4) begin
                sda_filt_prev <= sda_filtered;
                sda_filtered  <= sda_sync1;
            end
        end
    end

    // ------------------------------------------------------------
    // Edge / condition detection
    // ------------------------------------------------------------
    assign scl_rising_edge  = (scl_filtered == 1'b1) && (scl_filt_prev == 1'b0);
    assign scl_falling_edge = (scl_filtered == 1'b0) && (scl_filt_prev == 1'b1);
    assign start_cond = (scl_filtered == 1'b1) &&
                        (sda_filt_prev == 1'b1) && (sda_filtered == 1'b0);
    assign stop_cond  = (scl_filtered == 1'b1) &&
                        (sda_filt_prev == 1'b0) && (sda_filtered == 1'b1);

    // ------------------------------------------------------------
    // Internal registers and state
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_PTR,
        S_ACK_PTR,
        S_WRITE,
        S_ACK_WRITE,
        S_READ,
        S_ACK_READ
    } state_t;

    state_t      state, next_state;
    logic [7:0]   rx_shift;
    logic [7:0]   tx_shift;
    logic [3:0]   bitcnt;               // counts bits 0‑8
    logic [7:0]   ptr;                  // register pointer
    logic         rw_dir;               // 0 = write, 1 = read
    logic         master_ack;           // sampled ACK from master (read direction)

    // 8‑bit writable registers 0‑3
    logic [7:0]   reg_mem [0:3];

    // ------------------------------------------------------------
    // Register file read helper
    // ------------------------------------------------------------
    function automatic logic [7:0] reg_read(logic [7:0] p);
        case (p)
            8'd0:   reg_read = reg_mem[0];
            8'd1:   reg_read = reg_mem[1];
            8'd2:   reg_read = reg_mem[2];
            8'd3:   reg_read = reg_mem[3];
            8'd4:   reg_read = reg4_i;
            8'd5:   reg_read = reg5_i;
            8'd6:   reg_read = reg6_i;
            8'd7:   reg_read = reg7_i;
            default: reg_read = 8'd0;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // ------------------------------------------------------------
    // FSM – combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // default: stay in current state
        next_state = state;
        case (state)
            S_IDLE: begin
                if (start_cond) next_state = S_ADDR;
            end
            S_ADDR: begin
                if (bitcnt == 4'd8 && scl_falling_edge) next_state = S_ACK_ADDR;
            end
            S_ACK_ADDR: begin
                if (scl_rising_edge) begin
                    // after ACK bit released, decide next state
                    if (rx_shift[7:1] == 7'h3C) begin
                        rw_dir = rx_shift[0];
                        if (rw_dir == 1'b0)        // write transaction
                            next_state = S_PTR;
                        else                         // read transaction
                            next_state = S_READ;
                    end else begin
                        next_state = S_IDLE; // not addressed, go idle
                    end
                end
            end
            S_PTR: begin
                if (bitcnt == 4'd8 && scl_falling_edge) next_state = S_ACK_PTR;
            end
            S_ACK_PTR: begin
                if (scl_rising_edge) next_state = S_WRITE;
            end
            S_WRITE: begin
                if (bitcnt == 4'd8 && scl_falling_edge) next_state = S_ACK_WRITE;
            end
            S_ACK_WRITE: begin
                if (scl_rising_edge) next_state = S_WRITE; // stay in write for next byte
            end
            S_READ: begin
                if (bitcnt == 4'd8 && scl_falling_edge) next_state = S_ACK_READ;
            end
            S_ACK_READ: begin
                if (scl_rising_edge) begin
                    if (master_ack)    // ACK from master => continue
                        next_state = S_READ;
                    else               // NACK => wait for next START
                        next_state = S_IDLE;
                end
            end
            default: next_state = S_IDLE;
        endcase

        // A START condition at any time forces a new address phase
        if (start_cond) begin
            next_state = S_ADDR;
        end
        // A STOP condition always forces idle
        if (stop_cond) begin
            next_state = S_IDLE;
        end
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;
            sda_o        <= 1'b1;
            bitcnt       <= 4'd0;
            rx_shift     <= 8'd0;
            tx_shift     <= 8'd0;
            ptr          <= 8'd0;
            master_ack   <= 1'b0;
            // registers 0‑3 left in undefined state (as spec permits)
        end else begin
            // ----------------------------------------------------
            // Default release of SDA unless we actively drive low
            // ----------------------------------------------------
            if (state != S_ACK_ADDR && state != S_ACK_PTR &&
                state != S_ACK_WRITE && state != S_ACK_READ) begin
                // during data/addr phases we release line; actual drive occurs in ACK or READ states
                if (scl_rising_edge) sda_o <= 1'b1;
            end

            // ----------------------------------------------------
            // State actions
            // ----------------------------------------------------
            case (state)
                S_IDLE: begin
                    sda_o <= 1'b1;
                    bitcnt <= 4'd0;
                end
                S_ADDR: begin
                    if (scl_rising_edge) begin
                        rx_shift <= {rx_shift[6:0], sda_filtered};
                        bitcnt   <= bitcnt + 1'b1;
                    end
                end
                S_ACK_ADDR: begin
                    // drive ACK low during the ACK clock low period
                    if (scl_falling_edge) sda_o <= 1'b0;
                    // release after the rising edge (handled by default release above)
                end
                S_PTR: begin
                    if (scl_rising_edge) begin
                        rx_shift <= {rx_shift[6:0], sda_filtered};
                        bitcnt   <= bitcnt + 1'b1;
                    end
                end
                S_ACK_PTR: begin
                    if (scl_falling_edge) sda_o <= 1'b0;
                    if (scl_rising_edge) begin
                        ptr    <= rx_shift; // store pointer
                        bitcnt <= 4'd0;
                    end
                end
                S_WRITE: begin
                    if (scl_rising_edge) begin
                        rx_shift <= {rx_shift[6:0], sda_filtered};
                        bitcnt   <= bitcnt + 1'b1;
                    end
                end
                S_ACK_WRITE: begin
                    if (scl_falling_edge) sda_o <= 1'b0;
                    if (scl_rising_edge) begin
                        // write to registers 0‑3 if pointer selects them
                        if (ptr[7:2] == 6'b00) begin // ptr < 4
                            case (ptr[1:0])
                                2'b00: reg_mem[0] <= rx_shift;
                                2'b01: reg_mem[1] <= rx_shift;
                                2'b10: reg_mem[2] <= rx_shift;
                                2'b11: reg_mem[3] <= rx_shift;
                            endcase
                        end
                        // advance pointer (wrap automatically)
                        ptr   <= ptr + 1'b1;
                        bitcnt <= 4'd0;
                    end
                end
                S_READ: begin
                    // drive data bits on falling edge of SCL
                    if (scl_falling_edge) begin
                        // load tx_shift when first bit of a new byte is needed
                        if (bitcnt == 4'd0) begin
                            tx_shift <= reg_read(ptr);
                        end
                        sda_o <= tx_shift[7];
                    end
                    if (scl_rising_edge) begin
                        tx_shift <= {tx_shift[6:0], 1'b0};
                        bitcnt   <= bitcnt + 1'b1;
                    end
                end
                S_ACK_READ: begin
                    // during master ACK bit we release line (already released by default)
                    if (scl_rising_edge) begin
                        master_ack <= ~sda_filtered; // ACK = SDA low
                        if (master_ack) begin
                            ptr   <= ptr + 1'b1; // prepare next byte
                            bitcnt <= 4'd0;
                        end
                    end
                end
                default: ;
            endcase

            // ----------------------------------------------------
            // State transition
            // ----------------------------------------------------
            state <= next_state;
        end
    end
endmodule
