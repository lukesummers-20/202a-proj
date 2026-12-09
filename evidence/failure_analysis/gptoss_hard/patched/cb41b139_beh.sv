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
    // 1. Synchronise and debounce the asynchronous inputs
    // ------------------------------------------------------------
    logic scl_sync_0, scl_sync_1;
    logic sda_sync_0, sda_sync_1;

    always_ff @(posedge clk) begin
        scl_sync_0 <= scl;
        scl_sync_1 <= scl_sync_0;
        sda_sync_0 <= sda_i;
        sda_sync_1 <= sda_sync_0;
    end

    // Debounce – ignore pulses ≤4 clk cycles
    logic filtered_scl, filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;   // bus idle high
            filtered_sda <= 1'b1;
            scl_cnt       <= 3'd0;
            sda_cnt       <= 3'd0;
        end else begin
            // SCL
            if (scl_sync_1 == filtered_scl) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) filtered_scl <= scl_sync_1;
            end
            // SDA
            if (sda_sync_1 == filtered_sda) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) filtered_sda <= sda_sync_1;
            end
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection and START / STOP detection
    // ------------------------------------------------------------
    logic filtered_scl_d, filtered_sda_d;
    always_ff @(posedge clk) begin
        filtered_scl_d <= filtered_scl;
        filtered_sda_d <= filtered_sda;
    end

    localparam logic [6:0] DEV_ADDR = 7'h3C;   // 7‑bit address

    // Edge flags (single‑cycle pulses)
    wire scl_rising  = (!filtered_scl_d) && filtered_scl;
    wire scl_falling = filtered_scl_d && (!filtered_scl);
    wire start_cond  = filtered_scl && filtered_sda_d && (!filtered_sda); // falling SDA while SCL high
    wire stop_cond   = filtered_scl && (!filtered_sda_d) && filtered_sda;  // rising SDA while SCL high

    // ------------------------------------------------------------
    // 3. FSM definitions
    // ------------------------------------------------------------
    typedef enum logic [2:0] {
        IDLE,
        ADDR_RX,
        SEND_ACK,
        WRITE_PTR_RX,
        WRITE_DATA_RX,
        READ_TX,
        READ_ACK
    } state_e;

    typedef enum logic [1:0] {
        ACK_NONE,
        ACK_ADDR,
        ACK_PTR,
        ACK_DATA
    } ack_ctx_e;

    // ------------------------------------------------------------
    // 4. Registers and signals
    // ------------------------------------------------------------
    state_e    state, next_state;
    ack_ctx_e  ack_ctx;
    logic [7:0] rx_shift;
    logic [7:0] tx_shift;
    logic [7:0] pointer;
    logic       dir_write;     // 0 = master write, 1 = master read
    logic       addr_match;
    logic [2:0] bit_cnt;       // 0‑7 for data bits
    logic       master_ack;    // sampled ACK from master (0 = ACK)

    // ------------------------------------------------------------
    // 5. Sequential FSM – reset, start/stop handling, edge actions
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // synchronous reset (R10)
        if (rst) begin
            state       <= IDLE;
            sda_o       <= 1'b1;           // released
            reg0_o      <= 8'd0;
            reg1_o      <= 8'd0;
            reg2_o      <= 8'd0;
            reg3_o      <= 8'd0;
            pointer     <= 8'd0;
            rx_shift    <= 8'd0;
            tx_shift    <= 8'd0;
            bit_cnt     <= 3'd0;
            ack_ctx     <= ACK_NONE;
            addr_match  <= 1'b0;
            dir_write   <= 1'b0;
            master_ack  <= 1'b0;
        end else begin
            // ----------------------------------------------------
            // START condition – begin a new transfer (R1)
            // ----------------------------------------------------
            if (start_cond) begin
                state    <= ADDR_RX;
                bit_cnt  <= 3'd0;
                rx_shift <= 8'd0;
                ack_ctx  <= ACK_NONE;
                sda_o    <= 1'b1;   // release line
            end else if (stop_cond) begin
                // STOP – end current transfer, go idle
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                // ------------------------------------------------
                // Clock high‑edge actions – sample incoming bits
                // ------------------------------------------------
                if (scl_rising) begin
                    case (state)
                        ADDR_RX: begin
                            rx_shift <= {rx_shift[6:0], filtered_sda};
                            if (bit_cnt == 3'd7) begin
                                // address byte complete
                                addr_match <= (rx_shift[6:0] == DEV_ADDR);
                                dir_write  <= filtered_sda;       // 0 = write, 1 = read
                                ack_ctx    <= ACK_ADDR;
                                state      <= SEND_ACK;
                                bit_cnt    <= 3'd0;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                        WRITE_PTR_RX: begin
                            rx_shift <= {rx_shift[6:0], filtered_sda};
                            if (bit_cnt == 3'd7) begin
                                pointer <= {rx_shift[6:0], filtered_sda};
                                ack_ctx <= ACK_PTR;
                                state   <= SEND_ACK;
                                bit_cnt <= 3'd0;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                        WRITE_DATA_RX: begin
                            rx_shift <= {rx_shift[6:0], filtered_sda};
                            if (bit_cnt == 3'd7) begin
                                // write to registers 0‑3 if applicable
                                case (pointer)
                                    8'h00: reg0_o <= {rx_shift[6:0], filtered_sda};
                                    8'h01: reg1_o <= {rx_shift[6:0], filtered_sda};
                                    8'h02: reg2_o <= {rx_shift[6:0], filtered_sda};
                                    8'h03: reg3_o <= {rx_shift[6:0], filtered_sda};
                                    default: ; // read‑only or undefined – ignore
                                endcase
                                pointer <= pointer + 8'd1; // R5 pointer advance
                                ack_ctx <= ACK_DATA;
                                state   <= SEND_ACK;
                                bit_cnt <= 3'd0;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                        READ_ACK: begin
                            master_ack <= (filtered_sda == 1'b0); // 0 = ACK
                            if (master_ack) begin
                                // master ACKed – prepare next byte
                                pointer <= pointer + 8'd1;
                                case (pointer)
                                    8'h00: tx_shift <= reg0_o;
                                    8'h01: tx_shift <= reg1_o;
                                    8'h02: tx_shift <= reg2_o;
                                    8'h03: tx_shift <= reg3_o;
                                    8'h04: tx_shift <= reg4_i;
                                    8'h05: tx_shift <= reg5_i;
                                    8'h06: tx_shift <= reg6_i;
                                    8'h07: tx_shift <= reg7_i;
                                    default: tx_shift <= 8'h00;
                                endcase
                                bit_cnt <= 3'd0;
                                state   <= READ_TX;
                            end else begin
                                // NACK – stop transmitting
                                state <= IDLE;
                            end
                        end
                        default: ; // other states ignore rising edge
                    endcase
                end

                // ------------------------------------------------
                // Clock falling‑edge actions – drive SDA_O
                // ------------------------------------------------
                if (scl_falling) begin
                    case (state)
                        SEND_ACK: begin
                            // ACK generation (R2, R5)
                            if (ack_ctx == ACK_ADDR) begin
                                // only acknowledge if address matches
                                sda_o <= addr_match ? 1'b0 : 1'b1;
                            end else begin
                                // for pointer and data bytes always ACK
                                sda_o <= 1'b0;
                            end
                        end
                        READ_TX: begin
                            // transmit data bits (MSB first) (R6)
                            sda_o   <= tx_shift[7];
                            tx_shift <= {tx_shift[6:0], 1'b0};
                            if (bit_cnt == 3'd7) begin
                                // after last bit, next low phase will be ACK from master
                                state <= READ_ACK;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                        READ_ACK: begin
                            // release SDA during master's ACK bit (R8)
                            sda_o <= 1'b1;
                        end
                        default: begin
                            // idle or any other state – keep line released
                            sda_o <= 1'b1;
                        end
                    endcase
                end

                // ------------------------------------------------
                // Transition after ACK bit has been sent (R2 / R5)
                // ------------------------------------------------
                if (scl_rising && state == SEND_ACK) begin
                    case (ack_ctx)
                        ACK_ADDR: begin
                            if (addr_match) begin
                                if (dir_write) begin
                                    // Master wants to read – load first byte to send
                                    case (pointer)
                                        8'h00: tx_shift <= reg0_o;
                                        8'h01: tx_shift <= reg1_o;
                                        8'h02: tx_shift <= reg2_o;
                                        8'h03: tx_shift <= reg3_o;
                                        8'h04: tx_shift <= reg4_i;
                                        8'h05: tx_shift <= reg5_i;
                                        8'h06: tx_shift <= reg6_i;
                                        8'h07: tx_shift <= reg7_i;
                                        default: tx_shift <= 8'h00;
                                    endcase
                                    bit_cnt <= 3'd0;
                                    state   <= READ_TX;       // start transmission
                                end else begin
                                    // Master will write – next byte is register pointer
                                    state   <= WRITE_PTR_RX;
                                    bit_cnt <= 3'd0;
                                end
                            end else begin
                                state <= IDLE;               // NACKed address – ignore further bus activity
                            end
                        end
                        ACK_PTR: begin
                            // after pointer byte ACK, next bytes are data
                            state   <= WRITE_DATA_RX;
                            bit_cnt <= 3'd0;
                        end
                        ACK_DATA: begin
                            // after each data byte ACK, stay in write‑data state for next byte
                            state   <= WRITE_DATA_RX;
                            bit_cnt <= 3'd0;
                        end
                        default: state <= IDLE;
                    endcase
                end
            end
        end
    end
endmodule
