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
    // Glitch filter (ignore pulses ≤ 4 clk cycles)
    // ------------------------------------------------------------
    logic [3:0] scl_shift, sda_shift;
    logic       scl_f, sda_f;           // filtered levels
    logic       scl_f_d, sda_f_d;       // delayed for edge detection

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_shift <= 4'hF;
            sda_shift <= 4'hF;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
        end else begin
            scl_shift <= {scl_shift[2:0], scl};
            sda_shift <= {sda_shift[2:0], sda_i};

            // update filtered value only after 4 identical samples
            if (&scl_shift)       scl_f <= 1'b1;
            else if (~|scl_shift) scl_f <= 1'b0;

            if (&sda_shift)       sda_f <= 1'b1;
            else if (~|sda_shift) sda_f <= 1'b0;
        end
    end

    // delayed versions for edge detection
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f_d <= 1'b1;
            sda_f_d <= 1'b1;
        end else begin
            scl_f_d <= scl_f;
            sda_f_d <= sda_f;
        end
    end

    // edge detection on filtered signals
    logic scl_rise, scl_fall;
    assign scl_rise =  scl_f && !scl_f_d;
    assign scl_fall = !scl_f &&  scl_f_d;

    // START / STOP detection (filtered)
    logic start_cond, stop_cond;
    assign start_cond = (scl_f && sda_f_d && !sda_f); // falling SDA while SCL high
    assign stop_cond  = (scl_f && !sda_f_d &&  sda_f); // rising  SDA while SCL high

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,            // receiving address byte
        S_ACK_ADDR,        // acknowledge address
        S_WRITE_PTR,       // receiving pointer byte (write)
        S_ACK_WRITE_PTR,   // ack after pointer
        S_WRITE_DATA,     // receiving data byte (write)
        S_ACK_WRITE_DATA, // ack after data byte
        S_READ_DATA,      // transmitting data byte (read)
        S_ACK_READ_DATA   // master ACK/NACK after read byte
    } state_t;

    state_t           state, next_state;
    logic [7:0]       rx_shift;          // shift register for incoming byte
    logic [2:0]       bit_cnt;           // 0‑7 within a byte
    logic [7:0]       tx_byte;           // byte to be transmitted
    logic [2:0]       tx_bitcnt;         // bit counter for transmission
    logic [7:0]       pointer;           // register pointer (0‑255)
    logic             addr_match;        // address matches 0x3C
    logic             rw_dir;            // 0 = write, 1 = read
    // internal registers 0‑3
    logic [7:0]       reg0, reg1, reg2, reg3;

    // default assignments
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // synchronous reset
        if (rst) begin
            state          <= S_IDLE;
            sda_o          <= 1'b1;
            rx_shift       <= 8'd0;
            bit_cnt        <= 3'd0;
            tx_byte        <= 8'd0;
            tx_bitcnt      <= 3'd0;
            pointer        <= 8'd0;
            addr_match     <= 1'b0;
            rw_dir         <= 1'b0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            // release the line by default; concrete states may pull it low
            sda_o <= 1'b1;

            // a START always restarts a new transfer
            if (start_cond) begin
                state   <= S_ADDR;
                bit_cnt <= 3'd0;
            end else if (stop_cond) begin
                // STOP ends current transaction
                state <= S_IDLE;
            end else begin
                // regular state machine operation
                case (state)
                    // ------------------------------------------------
                    S_IDLE: begin
                        // stay idle until START
                    end
                    // ------------------------------------------------
                    S_ADDR: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 3'd7) begin
                                // address byte fully received
                                state <= S_ACK_ADDR;
                                // evaluate address
                                addr_match <= (rx_shift[7:1] == 7'h3C);
                                rw_dir     <= rx_shift[0];
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_ADDR: begin
                        // drive ACK low on the falling edge if address matches
                        if (scl_fall && addr_match) sda_o <= 1'b0;
                        if (scl_rise) begin
                            if (addr_match) begin
                                if (rw_dir) begin // READ
                                    // load first byte to transmit
                                    case (pointer)
                                        8'd0: tx_byte <= reg0;
                                        8'd1: tx_byte <= reg1;
                                        8'd2: tx_byte <= reg2;
                                        8'd3: tx_byte <= reg3;
                                        8'd4: tx_byte <= reg4_i;
                                        8'd5: tx_byte <= reg5_i;
                                        8'd6: tx_byte <= reg6_i;
                                        8'd7: tx_byte <= reg7_i;
                                        default: tx_byte <= 8'd0;
                                    endcase
                                    tx_bitcnt <= 3'd7;
                                    state <= S_READ_DATA;
                                end else begin // WRITE
                                    state <= S_WRITE_PTR;
                                    bit_cnt <= 3'd0;
                                end
                            end else begin
                                // not our address -> idle
                                state <= S_IDLE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_WRITE_PTR: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 3'd7) begin
                                // pointer byte received
                                pointer <= rx_shift; // capture pointer
                                state   <= S_ACK_WRITE_PTR;
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_WRITE_PTR: begin
                        if (scl_fall) sda_o <= 1'b0; // ACK
                        if (scl_rise) begin
                            // after ACK, be ready for data bytes (or STOP)
                            state   <= S_WRITE_DATA;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_WRITE_DATA: begin
                        if (scl_rise) begin
                            rx_shift <= {rx_shift[6:0], sda_f};
                            if (bit_cnt == 3'd7) begin
                                // data byte received
                                state <= S_ACK_WRITE_DATA;
                            end else begin
                                bit_cnt <= bit_cnt + 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_WRITE_DATA: begin
                        if (scl_fall) sda_o <= 1'b0; // ACK
                        if (scl_rise) begin
                            // store data if pointer 0‑3
                            case (pointer)
                                8'd0: reg0 <= rx_shift;
                                8'd1: reg1 <= rx_shift;
                                8'd2: reg2 <= rx_shift;
                                8'd3: reg3 <= rx_shift;
                                default: ; // registers 4‑255 are ignored
                            endcase
                            // increment pointer (wrap automatically)
                            pointer <= pointer + 1'b1;
                            // stay in write‑data state for further bytes
                            state   <= S_WRITE_DATA;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_READ_DATA: begin
                        // drive the current bit while SCL is low
                        if (scl_fall) begin
                            sda_o <= tx_byte[tx_bitcnt];
                        end
                        // after master samples, move to next bit
                        if (scl_rise) begin
                            if (tx_bitcnt == 3'd0) begin
                                // all 8 bits sent – now master ACK/NACK bit
                                state <= S_ACK_READ_DATA;
                            end else begin
                                tx_bitcnt <= tx_bitcnt - 1'b1;
                            end
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_READ_DATA: begin
                        // release the line (already default 1)
                        if (scl_rise) begin
                            // master drives SDA during this ACK bit
                            if (!sda_f) begin // master ACK (SDA low)
                                // advance pointer and load next byte
                                pointer <= pointer + 1'b1;
                                case (pointer + 1'b1) // pointer already incremented above
                                    8'd0: tx_byte <= reg0;
                                    8'd1: tx_byte <= reg1;
                                    8'd2: tx_byte <= reg2;
                                    8'd3: tx_byte <= reg3;
                                    8'd4: tx_byte <= reg4_i;
                                    8'd5: tx_byte <= reg5_i;
                                    8'd6: tx_byte <= reg6_i;
                                    8'd7: tx_byte <= reg7_i;
                                    default: tx_byte <= 8'd0;
                                endcase
                                tx_bitcnt <= 3'd7;
                                state <= S_READ_DATA;
                            end else begin
                                // NACK – stop transmitting, wait for STOP or new START
                                state <= S_IDLE;
                            end
                        end
                    end
                    default: begin
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
