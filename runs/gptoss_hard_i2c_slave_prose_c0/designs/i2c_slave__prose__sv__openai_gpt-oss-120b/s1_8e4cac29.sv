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
    // Glitch filtered versions of SCL and SDA
    // ------------------------------------------------------------
    logic [4:0] scl_sr, sda_sr;
    logic       scl_f, sda_f;          // filtered, stable signals
    logic       scl_f_prev, sda_f_prev;

    // Shift‑register based filter (ignore ≤4‑cycle glitches)
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sr      <= 5'd0;
            sda_sr      <= 5'd0;
            scl_f       <= 1'b0;
            sda_f       <= 1'b1;   // bus idle = released
            scl_f_prev  <= 1'b0;
            sda_f_prev  <= 1'b1;
        end else begin
            scl_sr <= {scl_sr[3:0], scl};
            sda_sr <= {sda_sr[3:0], sda_i};

            // update filtered value only when stable for 5 cycles
            if (scl_sr == 5'b11111) scl_f <= 1'b1;
            else if (scl_sr == 5'b00000) scl_f <= 1'b0;

            if (sda_sr == 5'b11111) sda_f <= 1'b1;
            else if (sda_sr == 5'b00000) sda_f <= 1'b0;

            scl_f_prev <= scl_f;
            sda_f_prev <= sda_f;
        end
    end

    // Edge detection (after filtering)
    logic scl_rising, scl_falling, start_det, stop_det;
    always_comb begin
        scl_rising  = (scl_f_prev  == 1'b0) && (scl_f  == 1'b1);
        scl_falling = (scl_f_prev  == 1'b1) && (scl_f  == 1'b0);
        start_det   = (sda_f_prev  == 1'b1) && (sda_f  == 1'b0) && (scl_f == 1'b1);
        stop_det    = (sda_f_prev  == 1'b0) && (sda_f  == 1'b1) && (scl_f == 1'b1);
    end

    // ------------------------------------------------------------
    // Registers (read/write)
    // ------------------------------------------------------------
    logic [7:0] reg_mem [0:3]; // registers 0‑3
    // continuous assignments for outputs
    always_comb begin
        reg0_o = reg_mem[0];
        reg1_o = reg_mem[1];
        reg2_o = reg_mem[2];
        reg3_o = reg_mem[3];
    end

    // ------------------------------------------------------------
    // Internal state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receive address byte
        S_ACK_ADDR,      // acknowledge address
        S_PTR,           // receive pointer byte (write direction)
        S_ACK_PTR,       // acknowledge pointer
        S_WRITE,         // receive data byte (write direction)
        S_ACK_WRITE,     // acknowledge data byte
        S_READ_PREP,     // load data to transmit
        S_READ_SEND,     // transmit 8 data bits
        S_READ_ACK_WAIT  // wait for master ACK/NACK
    } state_t;

    state_t   state, next_state;

    // Miscellaneous registers
    logic [7:0] rx_shift;    // shift register for received bytes
    logic [2:0] bit_cnt;     // 0‑7 counter
    logic       address_match;
    logic       rw_dir;      // 0 = write, 1 = read
    logic [7:0] ptr;         // register pointer
    logic [7:0] tx_shift;    // shift register for transmitted byte
    logic [7:0] data_buffer; // holds written data before ack
    logic       master_ack;  // sampled ACK from master (0 = ACK)

    // Output driver register (must only change while SCL is low)
    logic sda_o_reg;
    assign sda_o = sda_o_reg;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // reset everything
            state           <= S_IDLE;
            sda_o_reg       <= 1'b1; // released
            rx_shift        <= 8'd0;
            bit_cnt         <= 3'd0;
            address_match   <= 1'b0;
            rw_dir          <= 1'b0;
            ptr             <= 8'd0;
            tx_shift        <= 8'd0;
            data_buffer     <= 8'd0;
            master_ack      <= 1'b0;
        end else begin
            // --------------------------------------------------------
            // Global restart on START (any state)
            // --------------------------------------------------------
            if (start_det) begin
                state      <= S_ADDR;
                bit_cnt    <= 3'd7;
                rx_shift   <= 8'd0;
                sda_o_reg  <= 1'b1; // release before new address
            end else begin
                // --------------------------------------------------------
                // State machine
                // --------------------------------------------------------
                case (state)
                    // ----------------------------------------------------
                    S_IDLE: begin
                        // stay idle until START detected (handled above)
                        sda_o_reg <= 1'b1;
                    end
                    // ----------------------------------------------------
                    S_ADDR: begin
                        if (scl_rising) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                // address byte complete
                                address_match <= (rx_shift[7:1] == 7'h3C);
                                rw_dir        <= rx_shift[0];
                                state         <= S_ACK_ADDR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_ADDR: begin
                        // Drive ACK during the following low phase
                        if (scl_falling) begin
                            sda_o_reg <= address_match ? 1'b0 : 1'b1;
                        end
                        if (scl_rising) begin
                            sda_o_reg <= 1'b1; // release after ACK
                            if (address_match) begin
                                if (rw_dir == 1'b0) begin
                                    // write direction – expect pointer byte
                                    state   <= S_PTR;
                                    bit_cnt <= 3'd7;
                                    rx_shift<= 8'd0;
                                end else begin
                                    // read direction – prepare first data byte
                                    state <= S_READ_PREP;
                                end
                            end else begin
                                // not our address – go idle
                                state <= S_IDLE;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_PTR: begin
                        if (scl_rising) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                ptr   <= rx_shift; // store pointer
                                state <= S_ACK_PTR;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_PTR: begin
                        if (scl_falling) begin
                            sda_o_reg <= 1'b0; // ACK
                        end
                        if (scl_rising) begin
                            sda_o_reg <= 1'b1; // release
                            state      <= S_WRITE;
                            bit_cnt    <= 3'd7;
                            rx_shift   <= 8'd0;
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_WRITE: begin
                        if (scl_rising) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 0) begin
                                data_buffer <= rx_shift; // store received data
                                state       <= S_ACK_WRITE;
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_ACK_WRITE: begin
                        // Pull SDA low during ACK low phase
                        if (scl_falling) begin
                            sda_o_reg <= 1'b0;
                            // Update registers (if writable) before the falling edge ends
                            if (ptr[7:0] <= 8'd3) begin
                                reg_mem[ptr[1:0]] <= data_buffer;
                            end
                        end
                        if (scl_rising) begin
                            sda_o_reg <= 1'b1; // release after ACK
                            // Increment pointer (wrap)
                            ptr    <= ptr + 8'd1;
                            // Prepare for next data byte
                            state   <= S_WRITE;
                            bit_cnt <= 3'd7;
                            rx_shift<= 8'd0;
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_READ_PREP: begin
                        // Load data corresponding to current pointer
                        case (ptr[7:0])
                            8'd0:   tx_shift <= reg_mem[0];
                            8'd1:   tx_shift <= reg_mem[1];
                            8'd2:   tx_shift <= reg_mem[2];
                            8'd3:   tx_shift <= reg_mem[3];
                            8'd4:   tx_shift <= reg4_i;
                            8'd5:   tx_shift <= reg5_i;
                            8'd6:   tx_shift <= reg6_i;
                            8'd7:   tx_shift <= reg7_i;
                            default:tx_shift <= 8'd0;
                        endcase
                        state   <= S_READ_SEND;
                        bit_cnt <= 3'd7;
                    end
                    // ----------------------------------------------------
                    S_READ_SEND: begin
                        // Drive data bits while SCL is low
                        if (scl_falling) begin
                            sda_o_reg <= tx_shift[7];
                        end
                        if (scl_rising) begin
                            // Shift for next bit
                            tx_shift <= {tx_shift[6:0], 1'b0};
                            if (bit_cnt == 0) begin
                                // All bits sent, move to ACK wait
                                state   <= S_READ_ACK_WAIT;
                                sda_o_reg <= 1'b1; // release for master's ACK bit
                            end else begin
                                bit_cnt <= bit_cnt - 1;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    S_READ_ACK_WAIT: begin
                        // Sample master's ACK/NACK on the rising edge of SCL
                        if (scl_rising) begin
                            master_ack <= (sda_f == 1'b0) ? 1'b1 : 1'b0; // 1 = ACK
                            if (master_ack) begin
                                // ACK – advance pointer and send next byte
                                ptr       <= ptr + 8'd1;
                                state     <= S_READ_PREP;
                            end else begin
                                // NACK – stop transmitting until next START
                                state     <= S_IDLE;
                            end
                        end
                        if (stop_det) begin
                            state <= S_IDLE;
                        end
                    end
                    // ----------------------------------------------------
                    default: begin
                        state <= S_IDLE;
                    end
                endcase
            end // else (not start_det)
        end // else !rst
    end // always_ff

endmodule
