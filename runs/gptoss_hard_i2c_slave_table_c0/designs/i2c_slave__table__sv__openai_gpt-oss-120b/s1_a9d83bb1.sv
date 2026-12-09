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
    //  Synchronizers & glitch filters (simple two‑stage sync)
    // ------------------------------------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync_0 <= 1'b1;
            scl_sync_1 <= 1'b1;
            sda_sync_0 <= 1'b1;
            sda_sync_1 <= 1'b1;
        end else begin
            scl_sync_0 <= scl;
            scl_sync_1 <= scl_sync_0;
            sda_sync_0 <= sda_i;
            sda_sync_1 <= sda_sync_0;
        end
    end

    // filtered signals
    logic scl_f, sda_f;
    assign scl_f = scl_sync_1;
    assign sda_f = sda_sync_1;

    // ------------------------------------------------------------
    //  Edge detection (one‑cycle delayed)
    // ------------------------------------------------------------
    logic scl_prev, sda_prev;
    logic scl_rising, scl_falling;
    logic sda_rising, sda_falling;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_f;
            sda_prev <= sda_f;
        end
    end

    assign scl_rising  =  scl_f & ~scl_prev;
    assign scl_falling = ~scl_f &  scl_prev;
    assign sda_rising  =  sda_f & ~sda_prev;
    assign sda_falling = ~sda_f &  sda_prev;

    // ------------------------------------------------------------
    //  START / STOP detection
    // ------------------------------------------------------------
    wire start_cond = scl_f & sda_falling; // SDA falls while SCL high
    wire stop_cond  = scl_f & sda_rising;  // SDA rises while SCL high

    // ------------------------------------------------------------
    //  Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        ST_IDLE      = 3'd0,
        ST_RX_ADDR   = 3'd1,
        ST_TX_ACK    = 3'd2,
        ST_RX_DATA   = 3'd3,
        ST_TX_DATA   = 3'd4,
        ST_RX_ACK    = 3'd5
    } state_t;

    state_t           state, nxt_state;
    logic [7:0]       recv_shift;      // shift register for incoming bytes
    logic [7:0]       tx_shift;        // shift register for outgoing bytes
    logic [2:0]       bit_cnt;        // 0..7 data bits
    logic             dir;            // 0 = write, 1 = read (from address byte)
    logic [7:0]       pointer;        // register pointer
    logic [7:0]       addr_byte;      // captured address byte
    logic [7:0]       reg_mem [0:3];   // internal storage for registers 0‑3
    logic             ack_needed;     // 1 = this device should ACK address

    // ----------------------------------------------------------------
    //  Default sequential logic
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= ST_IDLE;
            recv_shift  <= 8'd0;
            tx_shift    <= 8'd0;
            bit_cnt     <= 3'd0;
            dir         <= 1'b0;
            pointer     <= 8'd0;
            ack_needed  <= 1'b0;
            sda_o       <= 1'b1;          // released after reset
        end else begin
            // --------------------------------------------------------------
            //   Global START / STOP handling (asynchronous to state)
            // --------------------------------------------------------------
            if (start_cond) begin
                state    <= ST_RX_ADDR;
                bit_cnt  <= 3'd0;
                recv_shift <= 8'd0;
                sda_o    <= 1'b1;          // release line during address phase
            end else if (stop_cond) begin
                state    <= ST_IDLE;
                sda_o    <= 1'b1;          // release line on STOP
            end else begin
                // ----------------------------------------------------------
                //   State machine – executed only when SCL is low for
                //   any change to SDA_O (compliance with “change only while SCL low”)
                // ----------------------------------------------------------
                if (!scl_f) begin
                    case (state)
                        ST_IDLE: begin
                            // stay idle, line released
                        end
                        // --------------------------------------------------
                        //  Receive address byte (8 bits)
                        // --------------------------------------------------
                        ST_RX_ADDR: begin
                            if (scl_rising) begin
                                recv_shift <= {recv_shift[6:0], sda_f};
                                if (bit_cnt == 3'd7) begin
                                    // address byte complete
                                    addr_byte  <= {recv_shift[6:0], sda_f};
                                    dir        <= sda_f;               // LSB of address byte
                                    ack_needed <= ( {recv_shift[6:0], sda_f}[7:1] == 7'h3C );
                                    nxt_state  <= ST_TX_ACK;
                                end
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                            if (bit_cnt == 3'd8) begin
                                state    <= ST_TX_ACK; // move to ACK after 8 bits
                            end
                        end
                        // --------------------------------------------------
                        //  Transmit ACK (pull SDA low for one clock)
                        // --------------------------------------------------
                        ST_TX_ACK: begin
                            // drive ACK (low) while SCL low
                            sda_o <= (ack_needed ? 1'b0 : 1'b1);
                            // after the master clocks the 9th pulse (SCL rising),
                            // we release the line and move to next state
                            if (scl_rising) begin
                                sda_o <= 1'b1; // release
                                if (ack_needed) begin
                                    if (dir == 1'b0) begin
                                        // write transfer
                                        state   <= ST_RX_DATA;
                                        bit_cnt <= 3'd0;
                                    end else begin
                                        // read transfer – load first byte to transmit
                                        // select data according to pointer
                                        case (pointer)
                                            8'd0: tx_shift <= reg_mem[0];
                                            8'd1: tx_shift <= reg_mem[1];
                                            8'd2: tx_shift <= reg_mem[2];
                                            8'd3: tx_shift <= reg_mem[3];
                                            8'd4: tx_shift <= reg4_i;
                                            8'd5: tx_shift <= reg5_i;
                                            8'd6: tx_shift <= reg6_i;
                                            8'd7: tx_shift <= reg7_i;
                                            default: tx_shift <= 8'd0;
                                        endcase
                                        state   <= ST_TX_DATA;
                                        bit_cnt <= 3'd0;
                                    end
                                end else begin
                                    // address not for us -> back to idle
                                    state <= ST_IDLE;
                                end
                            end
                        end
                        // --------------------------------------------------
                        //  Write transfer – receive data byte(s)
                        // --------------------------------------------------
                        ST_RX_DATA: begin
                            if (scl_rising) begin
                                recv_shift <= {recv_shift[6:0], sda_f};
                                if (bit_cnt == 3'd7) begin
                                    // full data byte received
                                    // write to appropriate register if in 0‑3
                                    case (pointer)
                                        8'd0: reg_mem[0] <= {recv_shift[6:0], sda_f};
                                        8'd1: reg_mem[1] <= {recv_shift[6:0], sda_f};
                                        8'd2: reg_mem[2] <= {recv_shift[6:0], sda_f};
                                        8'd3: reg_mem[3] <= {recv_shift[6:0], sda_f};
                                        default: ; // read‑only registers – ignore
                                    endcase
                                    // after write, increment pointer (wrap automatically)
                                    pointer <= pointer + 8'd1;
                                    // move to ACK after this byte
                                    nxt_state <= ST_TX_ACK;
                                end
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                            if (bit_cnt == 3'd8) begin
                                state   <= ST_TX_ACK;
                            end
                        end
                        // --------------------------------------------------
                        //  Read transfer – transmit data byte(s)
                        // --------------------------------------------------
                        ST_TX_DATA: begin
                            // Drive data bits (MSB first) while SCL low
                            sda_o <= tx_shift[7 - bit_cnt];
                            if (scl_rising) begin
                                if (bit_cnt == 3'd7) begin
                                    // last data bit transmitted – next is ACK from master
                                    state   <= ST_RX_ACK;
                                    bit_cnt <= 3'd0;
                                end else begin
                                    bit_cnt <= bit_cnt + 3'd1;
                                end
                            end
                        end
                        // --------------------------------------------------
                        //  Receive ACK from master after a transmitted byte
                        // --------------------------------------------------
                        ST_RX_ACK: begin
                            // Release line during ACK bit
                            sda_o <= 1'b1;
                            if (scl_rising) begin
                                // Sample master's ACK (0 = ACK, 1 = NACK)
                                if (sda_f == 1'b0) begin
                                    // Master ACKed – prepare next byte
                                    pointer <= pointer + 8'd1;
                                    case (pointer)
                                        8'd0: tx_shift <= reg_mem[0];
                                        8'd1: tx_shift <= reg_mem[1];
                                        8'd2: tx_shift <= reg_mem[2];
                                        8'd3: tx_shift <= reg_mem[3];
                                        8'd4: tx_shift <= reg4_i;
                                        8'd5: tx_shift <= reg5_i;
                                        8'd6: tx_shift <= reg6_i;
                                        8'd7: tx_shift <= reg7_i;
                                        default: tx_shift <= 8'd0;
                                    endcase
                                    state   <= ST_TX_DATA;
                                    bit_cnt <= 3'd0;
                                end else begin
                                    // NACK – stop transmitting, wait for next START
                                    state <= ST_IDLE;
                                end
                            end
                        end
                        default: state <= ST_IDLE;
                    endcase
                end
                // ----------------------------------------------------------
                //  Update state from temporary nxt_state (used after address)
                // ----------------------------------------------------------
                if (nxt_state != state) begin
                    state <= nxt_state;
                    nxt_state <= state; // clear
                end
            end
        end
    end

    // ------------------------------------------------------------
    //  Register outputs
    // ------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

endmodule
