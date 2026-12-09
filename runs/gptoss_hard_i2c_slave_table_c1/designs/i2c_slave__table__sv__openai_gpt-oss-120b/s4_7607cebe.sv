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
    // Synchronise and glitch‑filter the asynchronous inputs
    // --------------------------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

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

    // 5‑cycle stability filter (ignore pulses ≤4 cycles)
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_filt, sda_filt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            scl_cnt  <= 3'd0;
        end else if (scl_sync1 == scl_filt) begin
            scl_cnt <= 3'd0;
        end else begin
            scl_cnt <= scl_cnt + 3'd1;
            if (scl_cnt == 3'd4) begin
                scl_filt <= scl_sync1;
                scl_cnt  <= 3'd0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b1;
            sda_cnt  <= 3'd0;
        end else if (sda_sync1 == sda_filt) begin
            sda_cnt <= 3'd0;
        end else begin
            sda_cnt <= sda_cnt + 3'd1;
            if (sda_cnt == 3'd4) begin
                sda_filt <= sda_sync1;
                sda_cnt  <= 3'd0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Edge detection (after filtering)
    // --------------------------------------------------------------------
    logic scl_filt_prev, sda_filt_prev;
    logic scl_rising, scl_falling;
    logic start_cond, stop_cond;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_prev <= 1'b1;
            sda_filt_prev <= 1'b1;
        end else begin
            scl_filt_prev <= scl_filt;
            sda_filt_prev <= sda_filt;
        end
    end

    assign scl_rising  = (!scl_filt_prev) && scl_filt;
    assign scl_falling =  scl_filt_prev  && (!scl_filt);

    // START: falling SDA while SCL high
    assign start_cond = scl_filt && sda_filt_prev && (!sda_filt);
    // STOP: rising SDA while SCL high
    assign stop_cond  = scl_filt && (!sda_filt_prev) && sda_filt;

    // --------------------------------------------------------------------
    // State machine definition
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,          // receiving address byte
        S_ACK_ADDR,      // acknowledge address
        S_WR_PTR,        // receive register pointer
        S_ACK_PTR,       // acknowledge pointer
        S_WR_DATA,       // receive data byte (write)
        S_ACK_DATA,      // acknowledge data
        S_RD_PREP,       // prepare data for read
        S_RD_BIT,        // transmit bits to master
        S_RD_ACK_WAIT,   // wait for master's ACK
        S_IGNORE         // address mismatch: ignore until next START
    } state_t;

    state_t i2c_state;
    logic [7:0] ptr;               // register pointer
    logic [7:0] rx_shift;           // shift register for received byte
    logic [2:0] rx_bitcnt;          // 0‑7 for receive
    logic       rw_dir;             // 0=write, 1=read

    // internal writable registers
    logic [7:0] reg0, reg1, reg2, reg3;

    // transmit side
    logic [7:0] tx_shift;
    logic [2:0] tx_bitcnt;          // 0‑7

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // --------------------------------------------------------------------
    // Main state machine
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            // synchronous reset
            sda_o          <= 1'b1;
            i2c_state      <= S_IDLE;
            ptr            <= 8'd0;
            rx_shift       <= 8'd0;
            tx_shift       <= 8'd0;
            rx_bitcnt      <= 3'd0;
            tx_bitcnt      <= 3'd0;
            rw_dir         <= 1'b0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            // ----------------------------------------------------------------
            // START / STOP handling (asynchronous to SCL edges)
            // ----------------------------------------------------------------
            if (start_cond) begin
                // start of a new transfer, expect address byte
                i2c_state <= S_ADDR;
                rx_bitcnt <= 3'd0;
                sda_o     <= 1'b1;            // ensure released
            end else if (stop_cond) begin
                // end of current transfer
                i2c_state <= S_IDLE;
                sda_o     <= 1'b1;
            end else begin
                // ------------------------------------------------------------
                // Finite‑state machine driven by SCL edges
                // ------------------------------------------------------------
                case (i2c_state)
                    // --------------------------------------------------------
                    S_IDLE: begin
                        // stay idle until START
                    end
                    // --------------------------------------------------------
                    S_ADDR: begin
                        // receive address byte (8 bits)
                        if (scl_rising) begin
                            rx_shift   <= {rx_shift[6:0], sda_filt};
                            rx_bitcnt  <= rx_bitcnt + 3'd1;
                        end
                        // after the 8th bit, on the following falling edge drive ACK/NACK
                        if (rx_bitcnt == 3'd7 && scl_falling) begin
                            if (rx_shift[7:1] == 7'h3C) begin
                                // address match → ACK
                                sda_o    <= 1'b0;          // pull low for ACK
                                rw_dir   <= rx_shift[0];   // R/W direction
                                i2c_state<= S_ACK_ADDR;
                            end else begin
                                // address mismatch → NACK, ignore further traffic
                                sda_o    <= 1'b1;          // release line
                                i2c_state<= S_IGNORE;
                            end
                        end
                    end
                    // --------------------------------------------------------
                    S_ACK_ADDR: begin
                        // ACK bit has been driven low; release after master's ACK sample
                        if (scl_falling) begin
                            sda_o <= 1'b1;               // release line
                            if (rw_dir) begin
                                i2c_state <= S_RD_PREP; // read transfer
                            end else begin
                                // write transfer → next byte is register pointer
                                i2c_state <= S_WR_PTR;
                                rx_bitcnt <= 3'd0;
                            end
                        end
                    end
                    // --------------------------------------------------------
                    S_WR_PTR: begin
                        // receive register pointer byte
                        if (scl_rising) begin
                            rx_shift   <= {rx_shift[6:0], sda_filt};
                            rx_bitcnt  <= rx_bitcnt + 3'd1;
                        end
                        if (rx_bitcnt == 3'd7 && scl_falling) begin
                            ptr       <= rx_shift;       // store pointer
                            sda_o     <= 1'b0;           // ACK
                            i2c_state <= S_ACK_PTR;
                        end
                    end
                    // --------------------------------------------------------
                    S_ACK_PTR: begin
                        if (scl_falling) begin
                            sda_o     <= 1'b1;          // release
                            i2c_state <= S_WR_DATA;
                            rx_bitcnt <= 3'd0;
                        end
                    end
                    // --------------------------------------------------------
                    S_WR_DATA: begin
                        // receive data byte to write
                        if (scl_rising) begin
                            rx_shift   <= {rx_shift[6:0], sda_filt};
                            rx_bitcnt  <= rx_bitcnt + 3'd1;
                        end
                        if (rx_bitcnt == 3'd7 && scl_falling) begin
                            // write to internal registers if address 0‑3
                            case (ptr)
                                8'd0: reg0 <= rx_shift;
                                8'd1: reg1 <= rx_shift;
                                8'd2: reg2 <= rx_shift;
                                8'd3: reg3 <= rx_shift;
                                default: ; // read‑only or undefined → ignore
                            endcase
                            ptr       <= ptr + 8'd1;    // auto‑increment
                            sda_o     <= 1'b0;          // ACK
                            i2c_state <= S_ACK_DATA;
                        end
                    end
                    // --------------------------------------------------------
                    S_ACK_DATA: begin
                        if (scl_falling) begin
                            sda_o     <= 1'b1;          // release
                            // stay in write mode, ready for next data byte
                            i2c_state <= S_WR_DATA;
                            rx_bitcnt <= 3'd0;
                        end
                    end
                    // --------------------------------------------------------
                    S_RD_PREP: begin
                        // load byte to be transmitted according to pointer
                        case (ptr)
                            8'd0: tx_shift <= reg0;
                            8'd1: tx_shift <= reg1;
                            8'd2: tx_shift <= reg2;
                            8'd3: tx_shift <= reg3;
                            8'd4: tx_shift <= reg4_i;
                            8'd5: tx_shift <= reg5_i;
                            8'd6: tx_shift <= reg6_i;
                            8'd7: tx_shift <= reg7_i;
                            default: tx_shift <= 8'd0;
                        endcase
                        tx_bitcnt <= 3'd0;
                        i2c_state <= S_RD_BIT;
                    end
                    // --------------------------------------------------------
                    S_RD_BIT: begin
                        // transmit bits, MSB first, on each falling edge of SCL
                        if (scl_falling) begin
                            sda_o     <= tx_shift[7 - tx_bitcnt];
                            tx_bitcnt <= tx_bitcnt + 3'd1;
                            if (tx_bitcnt == 3'd7) begin
                                i2c_state <= S_RD_ACK_WAIT; // last bit sent
                            end
                        end
                    end
                    // --------------------------------------------------------
                    S_RD_ACK_WAIT: begin
                        // during master's ACK bit we must release the line
                        if (scl_falling) begin
                            sda_o <= 1'b1;               // release before ACK pulse
                        end
                        // sample master's ACK on rising edge
                        if (scl_rising) begin
                            if (sda_filt == 1'b0) begin
                                // master ACKed → continue with next byte
                                ptr       <= ptr + 8'd1;
                                // load next byte
                                case (ptr)
                                    8'd0: tx_shift <= reg0;
                                    8'd1: tx_shift <= reg1;
                                    8'd2: tx_shift <= reg2;
                                    8'd3: tx_shift <= reg3;
                                    8'd4: tx_shift <= reg4_i;
                                    8'd5: tx_shift <= reg5_i;
                                    8'd6: tx_shift <= reg6_i;
                                    8'd7: tx_shift <= reg7_i;
                                    default: tx_shift <= 8'd0;
                                endcase
                                tx_bitcnt <= 3'd0;
                                i2c_state <= S_RD_BIT;
                            end else begin
                                // NACK from master → stop transmitting
                                i2c_state <= S_IDLE;
                                sda_o     <= 1'b1;       // ensure released
                            end
                        end
                    end
                    // --------------------------------------------------------
                    S_IGNORE: begin
                        // remain here until a new START condition resets the state
                    end
                    // --------------------------------------------------------
                    default: begin
                        i2c_state <= S_IDLE;
                    end
                endcase
            end
        end
    end
endmodule
