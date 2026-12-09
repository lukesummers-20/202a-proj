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
    // --------------------------------------------------------------
    // Synchronizer + debounce for noisy asynchronous inputs
    // --------------------------------------------------------------
    logic scl_sync0, scl_sync1, scl_filt, scl_filt_d;
    logic sda_sync0, sda_sync1, sda_filt, sda_filt_d;

    // 2‑stage synchronizer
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

    // 5‑cycle debounce (ignore pulses ≤4 cycles)
    logic [2:0] scl_cnt;
    logic [2:0] sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            scl_cnt  <= 3'd0;
        end else if (scl_sync1 != scl_filt) begin
            if (scl_cnt == 3'd4) begin
                scl_filt <= scl_sync1;
                scl_cnt  <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
        end else begin
            scl_cnt <= 3'd0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b1;
            sda_cnt  <= 3'd0;
        end else if (sda_sync1 != sda_filt) begin
            if (sda_cnt == 3'd4) begin
                sda_filt <= sda_sync1;
                sda_cnt  <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end else begin
            sda_cnt <= 3'd0;
        end
    end

    // delayed versions for edge detection
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    // edge detection (after debounce)
    logic scl_rising, scl_falling;
    logic sda_rising, sda_falling;

    assign scl_rising  = (~scl_filt_d) & scl_filt;
    assign scl_falling = scl_filt & (~scl_filt_d);
    assign sda_rising  = (~sda_filt_d) & sda_filt;
    assign sda_falling = sda_filt & (~sda_filt_d);

    // --------------------------------------------------------------
    // I2C‑slave state machine
    // --------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,          // receiving address byte
        ST_ACK_ADDR,     // ACK after address
        ST_PTR,          // receiving pointer byte (write direction)
        ST_ACK_PTR,
        ST_WRITE,        // receiving data bytes (write direction)
        ST_ACK_WRITE,
        ST_READ,         // transmitting data bytes (read direction)
        ST_ACK_READ      // master ACK/NACK after a transmitted byte
    } state_t;

    state_t  state, nxt_state;
    logic [2:0] bit_cnt;           // 0‑7 for data bits
    logic [7:0] shift_reg;          // input shift register
    logic [7:0] tx_reg;             // transmission shift register
    logic [7:0] ptr;                // register pointer
    logic [7:0] write_data;         // data byte received to be written
    logic       dir_write;          // address direction: 0 = write, 1 = read
    logic       addr_match;         // address matches 0x3C
    logic       ack_phase;          // 0 = not yet acked, 1 = ack bit seen
    logic       master_ack;         // sampled ACK from master (0 = ACK, 1 = NACK)

    // internal storage for registers 0‑3
    logic [7:0] reg_mem [0:3];

    // --------------------------------------------------------------
    // Helper: read a register given a pointer
    // --------------------------------------------------------------
    function automatic logic [7:0] read_reg (input logic [7:0] p);
        case (p)
            8'd0:   read_reg = reg_mem[0];
            8'd1:   read_reg = reg_mem[1];
            8'd2:   read_reg = reg_mem[2];
            8'd3:   read_reg = reg_mem[3];
            8'd4:   read_reg = reg4_i;
            8'd5:   read_reg = reg5_i;
            8'd6:   read_reg = reg6_i;
            8'd7:   read_reg = reg7_i;
            default: read_reg = 8'h00;
        endcase
    endfunction

    // --------------------------------------------------------------
    // Sequential logic: state machine and data handling
    // --------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= ST_IDLE;
            nxt_state   <= ST_IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
            tx_reg      <= 8'd0;
            ptr         <= 8'd0;
            write_data  <= 8'd0;
            dir_write   <= 1'b0;
            addr_match  <= 1'b0;
            ack_phase   <= 1'b0;
            master_ack  <= 1'b1;
            sda_o       <= 1'b1;               // release line
            // clear registers 0‑3
            reg_mem[0]  <= 8'd0;
            reg_mem[1]  <= 8'd0;
            reg_mem[2]  <= 8'd0;
            reg_mem[3]  <= 8'd0;
        end else begin
            // ---------- START condition detection ----------
            if (sda_falling && scl_filt) begin
                // start condition resets transaction
                state     <= ST_ADDR;
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
                sda_o     <= 1'b1; // release line, will drive later
            end else begin
                // ---------- normal state machine ----------
                case (state)
                    ST_IDLE: begin
                        // stay idle until a START is seen
                        sda_o <= 1'b1;
                    end

                    // ---- Receive address byte ----
                    ST_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // full address byte received
                                addr_match <= (shift_reg[7:1] == 7'h3C);
                                dir_write  <= shift_reg[0]; // 0 = write, 1 = read
                                nxt_state  <= (shift_reg[0] ? ST_READ : ST_PTR);
                                state      <= ST_ACK_ADDR;
                                ack_phase  <= 1'b0;
                            end
                        end
                    end

                    // ---- ACK after address ----
                    ST_ACK_ADDR: begin
                        // drive ACK low
                        sda_o <= 1'b0;
                        // wait for an entire SCL cycle
                        if (scl_rising) ack_phase <= 1'b1;
                        if (ack_phase && scl_falling) begin
                            sda_o <= 1'b1; // release line after ACK
                            ack_phase <= 1'b0;
                            if (addr_match) begin
                                state <= nxt_state;
                                bit_cnt <= 3'd0;
                            end else begin
                                state <= ST_IDLE; // ignore rest of transfer
                            end
                        end
                    end

                    // ---- Receive pointer byte (write direction) ----
                    ST_PTR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                ptr       <= {shift_reg[7:0]};
                                state     <= ST_ACK_PTR;
                                ack_phase <= 1'b0;
                            end
                        end
                    end

                    ST_ACK_PTR: begin
                        sda_o <= 1'b0; // ACK low
                        if (scl_rising) ack_phase <= 1'b1;
                        if (ack_phase && scl_falling) begin
                            sda_o <= 1'b1; // release
                            ack_phase <= 1'b0;
                            state <= ST_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ---- Receive data bytes (write) ----
                    ST_WRITE: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                write_data <= {shift_reg[7:0]};
                                state      <= ST_ACK_WRITE;
                                ack_phase  <= 1'b0;
                            end
                        end
                    end

                    ST_ACK_WRITE: begin
                        sda_o <= 1'b0; // ACK low
                        if (scl_rising) ack_phase <= 1'b1;
                        if (ack_phase && scl_falling) begin
                            sda_o <= 1'b1; // release after ACK
                            // perform write if pointer points to 0‑3
                            if (ptr[7:0] < 8'd4) begin
                                reg_mem[ptr[1:0]] <= write_data;
                            end
                            // increment pointer (wrap 8‑bit)
                            ptr    <= ptr + 8'd1;
                            ack_phase <= 1'b0;
                            state  <= ST_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end

                    // ---- Transmit data bytes (read) ----
                    ST_READ: begin
                        // Load tx_reg when entering state
                        if (bit_cnt == 3'd0 && scl_falling) begin
                            tx_reg <= read_reg(ptr);
                        end
                        // Drive data on SDA while SCL low
                        if (scl_falling) begin
                            sda_o <= tx_reg[7 - bit_cnt];
                        end
                        if (scl_rising) begin
                            bit_cnt <= bit_cnt + 3'd1;
                            if (bit_cnt == 3'd7) begin
                                // after last bit, move to ACK from master
                                state <= ST_ACK_READ;
                                ack_phase <= 1'b0;
                                master_ack <= 1'b1; // default NACK
                            end
                        end
                    end

                    ST_ACK_READ: begin
                        // Release line so master can drive ACK/NACK
                        sda_o <= 1'b1;
                        // Sample master's ACK on the rising edge of SCL
                        if (scl_rising) begin
                            master_ack <= sda_filt; // 0 = ACK, 1 = NACK
                            ack_phase  <= 1'b1;
                        end
                        // After the ACK bit completes (falling edge) decide next step
                        if (ack_phase && scl_falling) begin
                            // Increment pointer after the transmitted byte
                            ptr <= ptr + 8'd1;
                            if (master_ack == 1'b0) begin
                                // Master ACKed, send next byte
                                state   <= ST_READ;
                                bit_cnt <= 3'd0;
                            end else begin
                                // NACK, finish transaction
                                state   <= ST_IDLE;
                            end
                            ack_phase <= 1'b0;
                        end
                    end

                    default: begin
                        state <= ST_IDLE;
                    end
                endcase
            end
        end
    end

    // --------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
