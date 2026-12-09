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
    // Parameters
    // ------------------------------------------------------------
    localparam int GLITCH_MAX = 4; // pulses ≤4 clk cycles are ignored

    // ------------------------------------------------------------
    // Types
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_ADDR,
        ST_ACK_ADDR,
        ST_RECV_PTR,
        ST_ACK_PTR,
        ST_WRITE,
        ST_ACK_WRITE,
        ST_READ,
        ST_MASTER_ACK
    } state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    logic [7:0] reg0, reg1, reg2, reg3;          // RW registers
    logic [7:0] ptr;                              // register pointer

    logic [7:0] shift_rx, shift_tx;               // shift registers
    logic [2:0] bit_cnt;                         // 0‑7
    logic       addr_match;                      // address compare flag
    logic       rw_dir;                           // 0 = write, 1 = read
    logic       drive_low;                       // 1 = drive SDA low, 0 = release

    // ------------------------------------------------------------
    // Input debouncing (glitch filter)
    // ------------------------------------------------------------
    logic scl_sync, sda_sync;
    logic [2:0] scl_cnt, sda_cnt;
    logic scl_prev, sda_prev;
    logic scl_rising, scl_falling;
    logic start_cond, stop_cond;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync   <= 1'b1;
            sda_sync   <= 1'b1;
            scl_cnt    <= 3'd0;
            sda_cnt    <= 3'd0;
            scl_prev   <= 1'b1;
            sda_prev   <= 1'b1;
            scl_rising <= 1'b0;
            scl_falling<= 1'b0;
            start_cond <= 1'b0;
            stop_cond  <= 1'b0;
        end else begin
            // SCL debouncing
            if (scl == scl_sync) begin
                scl_cnt <= 3'd0;
            end else begin
                if (scl_cnt == GLITCH_MAX) begin
                    scl_sync <= scl;
                    scl_cnt  <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 1;
                end
            end
            // SDA debouncing
            if (sda_i == sda_sync) begin
                sda_cnt <= 3'd0;
            end else begin
                if (sda_cnt == GLITCH_MAX) begin
                    sda_sync <= sda_i;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 1;
                end
            end

            // Edge detection (after debouncing)
            scl_rising  <=  scl_sync && !scl_prev;
            scl_falling <= !scl_sync &&  scl_prev;
            start_cond  <=  scl_sync &&  sda_prev && !sda_sync; // falling SDA while SCL high
            stop_cond   <=  scl_sync && !sda_prev &&  sda_sync; // rising SDA while SCL high

            scl_prev <= scl_sync;
            sda_prev <= sda_sync;
        end
    end

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    state_t state;

    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= ST_IDLE;
            bit_cnt      <= 3'd0;
            shift_rx     <= 8'd0;
            shift_tx     <= 8'd0;
            addr_match   <= 1'b0;
            rw_dir       <= 1'b0;
            ptr          <= 8'd0;
        end else begin
            // Start condition overrides everything
            if (start_cond) begin
                state    <= ST_ADDR;
                bit_cnt  <= 3'd0;
                // other registers keep previous values
            end else if (stop_cond) begin
                // STOP ends any ongoing transfer
                state    <= ST_IDLE;
            end else begin
                unique case (state)
                    ST_IDLE: begin
                        // wait for start
                    end
                    // ------------------------------------------------
                    // RECEIVE ADDRESS BYTE
                    // ------------------------------------------------
                    ST_ADDR: begin
                        if (scl_rising) begin
                            shift_rx <= {shift_rx[6:0], sda_sync};
                            bit_cnt  <= bit_cnt + 1;
                            if (bit_cnt == 3'd7) begin
                                // capture address fields
                                addr_match <= ( {shift_rx[6:0], sda_sync}[7:1] == 7'h3C );
                                rw_dir     <= {shift_rx[6:0], sda_sync}[0];
                                state      <= ST_ACK_ADDR;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK ADDRESS
                    // ------------------------------------------------
                    ST_ACK_ADDR: begin
                        if (scl_rising) begin
                            if (addr_match) begin
                                if (rw_dir) begin
                                    // read transfer – load first data byte
                                    shift_tx <= read_byte(ptr);
                                    bit_cnt  <= 3'd0;
                                    state    <= ST_READ;
                                end else begin
                                    // write transfer – expect pointer byte next
                                    state    <= ST_RECV_PTR;
                                    bit_cnt  <= 3'd0;
                                end
                            end else begin
                                // NACK – back to idle
                                state <= ST_IDLE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // RECEIVE POINTER BYTE (write direction)
                    // ------------------------------------------------
                    ST_RECV_PTR: begin
                        if (scl_rising) begin
                            shift_rx <= {shift_rx[6:0], sda_sync};
                            bit_cnt  <= bit_cnt + 1;
                            if (bit_cnt == 3'd7) begin
                                ptr   <= {shift_rx[6:0], sda_sync};
                                state <= ST_ACK_PTR;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK POINTER
                    // ------------------------------------------------
                    ST_ACK_PTR: begin
                        if (scl_rising) begin
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    // RECEIVE DATA BYTE (write direction)
                    // ------------------------------------------------
                    ST_WRITE: begin
                        if (scl_rising) begin
                            shift_rx <= {shift_rx[6:0], sda_sync};
                            bit_cnt  <= bit_cnt + 1;
                            if (bit_cnt == 3'd7) begin
                                // write to RW registers if address in 0‑3
                                case (ptr)
                                    8'd0: reg0 <= {shift_rx[6:0], sda_sync};
                                    8'd1: reg1 <= {shift_rx[6:0], sda_sync};
                                    8'd2: reg2 <= {shift_rx[6:0], sda_sync};
                                    8'd3: reg3 <= {shift_rx[6:0], sda_sync};
                                    default: ; // ignore other addresses
                                endcase
                                ptr       <= ptr + 1;
                                state     <= ST_ACK_WRITE;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // ACK DATA BYTE (write direction)
                    // ------------------------------------------------
                    ST_ACK_WRITE: begin
                        if (scl_rising) begin
                            state   <= ST_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    // READ: transmit data byte
                    // ------------------------------------------------
                    ST_READ: begin
                        if (scl_rising) begin
                            // shift after master has sampled the bit
                            shift_tx <= {shift_tx[6:0], 1'b0};
                            bit_cnt  <= bit_cnt + 1;
                            if (bit_cnt == 3'd7) begin
                                ptr   <= ptr + 1; // increment after whole byte
                                state <= ST_MASTER_ACK;
                            end
                        end
                    end
                    // ------------------------------------------------
                    // MASTER ACK after a read byte
                    // ------------------------------------------------
                    ST_MASTER_ACK: begin
                        if (scl_rising) begin
                            if (sda_sync == 1'b0) begin
                                // master ACKs – send next byte
                                shift_tx <= read_byte(ptr);
                                bit_cnt  <= 3'd0;
                                state    <= ST_READ;
                            end else begin
                                // NACK – stop transmitting
                                state <= ST_IDLE;
                            end
                        end
                    end
                    default: state <= ST_IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // Data source for reads
    // ------------------------------------------------------------
    function automatic logic [7:0] read_byte (input logic [7:0] addr);
        begin
            case (addr)
                8'd0:   read_byte = reg0;
                8'd1:   read_byte = reg1;
                8'd2:   read_byte = reg2;
                8'd3:   read_byte = reg3;
                8'd4:   read_byte = reg4_i;
                8'd5:   read_byte = reg5_i;
                8'd6:   read_byte = reg6_i;
                8'd7:   read_byte = reg7_i;
                default:read_byte = 8'h00;
            endcase
        end
    endfunction

    // ------------------------------------------------------------
    // Drive SDA (only when SCL is low)
    // ------------------------------------------------------------
    always_comb begin
        // default: release line
        drive_low = 1'b0;
        unique case (state)
            ST_ACK_ADDR: begin
                drive_low = addr_match ? 1'b1 : 1'b0; // ACK only if address matches
            end
            ST_ACK_PTR,
            ST_ACK_WRITE: begin
                drive_low = 1'b1; // ACK low
            end
            ST_READ: begin
                // transmit current MSB
                drive_low = shift_tx[7] ? 1'b0 : 1'b1;
            end
            default: drive_low = 1'b0;
        endcase
    end

    // Update output only while SCL low
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o <= 1'b1; // release
        end else if (!scl_sync) begin
            sda_o <= drive_low ? 1'b0 : 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Connect registers to outputs
    // ------------------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

endmodule
