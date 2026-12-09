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
    // 1. Input synchronisation and glitch filtering (ignore ≤4 clk cycles)
    // ------------------------------------------------------------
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

    // filtered (stable) signals
    logic filtered_scl, filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl <= 1'b1;
            filtered_sda <= 1'b1;
            scl_cnt      <= 3'd0;
            sda_cnt      <= 3'd0;
        end else begin
            // SCL filter
            if (scl_sync1 == filtered_scl) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                filtered_scl <= scl_sync1;
                scl_cnt      <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 1;
            end
            // SDA filter
            if (sda_sync1 == filtered_sda) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                filtered_sda <= sda_sync1;
                sda_cnt      <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 1;
            end
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection on filtered signals
    // ------------------------------------------------------------
    logic filtered_scl_d, filtered_sda_d;

    always_ff @(posedge clk) begin
        if (rst) begin
            filtered_scl_d <= 1'b1;
            filtered_sda_d <= 1'b1;
        end else begin
            filtered_scl_d <= filtered_scl;
            filtered_sda_d <= filtered_sda;
        end
    end

    wire scl_rising  = ~filtered_scl_d & filtered_scl;
    wire scl_falling =  filtered_scl_d & ~filtered_scl;
    wire start_cond  =  filtered_scl & filtered_sda_d & ~filtered_sda;
    wire stop_cond   =  filtered_scl & ~filtered_sda_d & filtered_sda;

    // ------------------------------------------------------------
    // 3. Registers and internal state
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_NACK_ADDR,
        S_REG_PTR,
        S_ACK_PTR,
        S_WRITE,
        S_ACK_WRITE,
        S_READ,
        S_ACK_READ
    } state_t;

    state_t                     state, nxt_state;
    logic [7:0]                 shift_reg;      // used for both Rx and Tx
    logic [2:0]                 bit_cnt;        // 0‑7 for data bits
    logic [7:0]                 ptr;            // register pointer
    logic [7:0]                 regs [0:3];     // internal RW registers
    logic                       rw_dir;         // 0 = write, 1 = read (from address)
    logic                       address_match; // address compare result
    logic [7:0]                 data_to_send;   // byte being transmitted in read
    // expose registers
    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    // ------------------------------------------------------------
    // 4. Helper function to read a byte based on pointer
    // ------------------------------------------------------------
    function automatic logic [7:0] read_byte (input logic [7:0] p);
        case (p)
            8'd0:  read_byte = regs[0];
            8'd1:  read_byte = regs[1];
            8'd2:  read_byte = regs[2];
            8'd3:  read_byte = regs[3];
            8'd4:  read_byte = reg4_i;
            8'd5:  read_byte = reg5_i;
            8'd6:  read_byte = reg6_i;
            8'd7:  read_byte = reg7_i;
            default: read_byte = 8'h00;
        endcase
    endfunction

    // ------------------------------------------------------------
    // 5. Sequential state and data handling
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            shift_reg   <= 8'd0;
            bit_cnt     <= 3'd0;
            ptr         <= 8'd0;
            rw_dir      <= 1'b0;
            address_match <= 1'b0;
            data_to_send <= 8'd0;
            // registers retain undefined values per spec
            sda_o       <= 1'b1;                // released
        end else begin
            // default keep sda_o (only change on scl_falling or start/stop)
            if (start_cond) begin
                state     <= S_ADDR;
                bit_cnt   <= 3'd0;
                sda_o     <= 1'b1;               // release line on START
            end else if (stop_cond) begin
                state     <= S_IDLE;
                sda_o     <= 1'b1;               // release line on STOP
            end else begin
                case (state)
                    // ------------------------------------------------
                    S_IDLE: begin
                        // stay idle until START (handled above)
                    end
                    // ------------------------------------------------
                    S_ADDR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        // after receiving 8th bit and the following falling edge, move to ACK/NACK
                        if (bit_cnt == 3'd7 && scl_falling) begin
                            address_match <= (shift_reg[7:1] == 7'h3C);
                            rw_dir        <= shift_reg[0];
                            state         <= address_match ? S_ACK_ADDR : S_NACK_ADDR;
                            bit_cnt       <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_ADDR: begin
                        // drive ACK low on falling edge (handled in sda_o block)
                        if (scl_falling) begin
                            state <= rw_dir ? S_READ : S_REG_PTR; // read = 1, write = 0
                        end
                    end
                    // ------------------------------------------------
                    S_NACK_ADDR: begin
                        // stay here until next START (already taken care of)
                    end
                    // ------------------------------------------------
                    S_REG_PTR: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        if (bit_cnt == 3'd7 && scl_falling) begin
                            ptr     <= shift_reg;          // store pointer byte
                            state   <= S_ACK_PTR;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_PTR: begin
                        // ACK low driven on falling edge
                        if (scl_falling) begin
                            state <= S_WRITE;             // next bytes are data
                        end
                    end
                    // ------------------------------------------------
                    S_WRITE: begin
                        if (scl_rising) begin
                            shift_reg <= {shift_reg[6:0], filtered_sda};
                            bit_cnt   <= bit_cnt + 1;
                        end
                        if (bit_cnt == 3'd7 && scl_falling) begin
                            // write to RW registers 0‑3 if pointer in range
                            if (ptr[7:2] == 6'b0) begin
                                case (ptr[1:0])
                                    2'd0: regs[0] <= shift_reg;
                                    2'd1: regs[1] <= shift_reg;
                                    2'd2: regs[2] <= shift_reg;
                                    2'd3: regs[3] <= shift_reg;
                                endcase
                            end
                            ptr   <= ptr + 1;               // pointer auto‑increment
                            state <= S_ACK_WRITE;
                            bit_cnt <= 3'd0;
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_WRITE: begin
                        // ACK low driven on falling edge
                        if (scl_falling) begin
                            state <= S_WRITE;             // stay in write mode for next byte
                        end
                    end
                    // ------------------------------------------------
                    S_READ: begin
                        // load byte to be transmitted
                        if (scl_falling) begin
                            data_to_send <= read_byte(ptr);
                            bit_cnt      <= 3'd0;
                            state        <= S_READ; // stay, bit transmission handled below
                        end
                        if (scl_falling) begin
                            // handled in sda_o driving block
                        end
                        // bit transmission (handled in sda_o block)
                        if (scl_falling) begin
                            // after sending 8 bits move to ACK_READ
                            if (bit_cnt == 3'd7) begin
                                state <= S_ACK_READ;
                            end
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                    // ------------------------------------------------
                    S_ACK_READ: begin
                        // release line (sda_o stays high)
                        if (scl_rising) begin
                            logic master_ack;
                            master_ack = (filtered_sda == 1'b0); // 0 = ACK
                            if (master_ack) begin
                                ptr          <= ptr + 1;
                                data_to_send <= read_byte(ptr + 1);
                                state        <= S_READ;
                                bit_cnt      <= 3'd0;
                            end else begin
                                state        <= S_IDLE; // wait for next START
                            end
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

    // ------------------------------------------------------------
    // 6. sda_o driver – changes only while SCL is low
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o <= 1'b1;
        end else begin
            if (start_cond || stop_cond) begin
                sda_o <= 1'b1;                 // release on bus reset events
            end else if (scl_falling) begin
                case (state)
                    S_ACK_ADDR,
                    S_ACK_PTR,
                    S_ACK_WRITE: sda_o <= 1'b0; // pull low for ACK
                    S_READ: begin
                        // drive data bit (MSB first)
                        sda_o <= data_to_send[7 - bit_cnt] ? 1'b1 : 1'b0;
                    end
                    default: sda_o <= 1'b1;     // release line
                endcase
            end
        end
    end
endmodule
