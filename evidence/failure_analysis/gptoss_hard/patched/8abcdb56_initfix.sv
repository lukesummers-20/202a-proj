/* verilator lint_off BLKANDNBLK */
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
    // Glitch‑filtered I2C signals (minimum 5 clk cycles stable)
    // ------------------------------------------------------------
    logic        scl_sync, sda_sync;
    logic [2:0]  scl_cnt, sda_cnt;
    logic        scl_filt, sda_filt;
    logic        scl_filt_d, sda_filt_d;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync    <= 1'b1;
            sda_sync    <= 1'b1;
            scl_cnt     <= 3'd0;
            sda_cnt     <= 3'd0;
            scl_filt    <= 1'b1;
            sda_filt    <= 1'b1;
        end else begin
            // sample inputs
            scl_sync <= scl;
            sda_sync <= sda_i;

            // SCL filter
            if (scl_sync == scl_filt) begin
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
                if (scl_cnt == 3'd4) begin
                    scl_filt <= scl_sync;
                    scl_cnt  <= 3'd0;
                end
            end

            // SDA filter
            if (sda_sync == sda_filt) begin
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
                if (sda_cnt == 3'd4) begin
                    sda_filt <= sda_sync;
                    sda_cnt  <= 3'd0;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // Edge detection on filtered signals
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    logic scl_rising; assign scl_rising = (~scl_filt_d) &  scl_filt;
    logic scl_falling; assign scl_falling = scl_filt_d  & (~scl_filt);
    logic start_cond; assign start_cond = scl_filt &  sda_filt_d & (~sda_filt); // SDA falls while SCL high
    logic stop_cond; assign stop_cond = scl_filt & (~sda_filt_d) &  sda_filt; // SDA rises while SCL high

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        IDLE,
        ADDR,
        ACK_ADDR,
        WRITE_PTR,
        ACK_PTR,
        WRITE_DATA,
        ACK_DATA,
        READ_SEND,
        READ_WAIT_ACK
    } state_t;

    state_t          state, state_next;
    logic [7:0]      addr_byte,   addr_byte_next;
    logic            dir_write,   dir_write_next;   // 0 = write, 1 = read
    logic            addr_match,  addr_match_next;
    logic [7:0]      pointer,     pointer_next;
    logic [7:0]      shift_reg,   shift_next;
    logic [2:0]      bit_cnt,     bit_cnt_next;   // counts bits 0..7
    logic [7:0]      reg0_int,    reg0_next;
    logic [7:0]      reg1_int,    reg1_next;
    logic [7:0]      reg2_int,    reg2_next;
    logic [7:0]      reg3_int,    reg3_next;
    logic            sda_o_reg,   sda_o_next;    // 1 = released, 0 = pull low
    logic            master_ack;                    // sampled during read

    // ------------------------------------------------------------
    // Function to read a byte based on pointer
    // ------------------------------------------------------------
    function automatic logic [7:0] read_byte (input logic [7:0] ptr);
        case (ptr)
            8'd0:   read_byte = reg0_int;
            8'd1:   read_byte = reg1_int;
            8'd2:   read_byte = reg2_int;
            8'd3:   read_byte = reg3_int;
            8'd4:   read_byte = reg4_i;
            8'd5:   read_byte = reg5_i;
            8'd6:   read_byte = reg6_i;
            8'd7:   read_byte = reg7_i;
            default:read_byte = 8'd0;
        endcase
    endfunction

    // ------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------
    always_comb begin
        // default stay
        state_next      = state;
        addr_byte_next  = addr_byte;
        dir_write_next  = dir_write;
        addr_match_next = addr_match;
        pointer_next    = pointer;
        shift_next      = shift_reg;
        bit_cnt_next    = bit_cnt;
        reg0_next       = reg0_int;
        reg1_next       = reg1_int;
        reg2_next       = reg2_int;
        reg3_next       = reg3_int;
        sda_o_next      = sda_o_reg;

        // Asynchronous start or stop overrides everything
        if (start_cond) begin
            // begin new transfer, reset to address byte reception
            state_next   = ADDR;
            bit_cnt_next = 3'd0;
            shift_next   = 8'd0;
            sda_o_next   = 1'b1;           // release line
        end else if (stop_cond) begin
            state_next = IDLE;
            sda_o_next = 1'b1;
        end else begin
            unique case (state)
                IDLE: begin
                    // nothing, wait for start_cond
                end
                // ----------------------------------------------------
                // Receive address byte
                // ----------------------------------------------------
                ADDR: begin
                    if (scl_rising) begin
                        shift_next = {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd7) begin
                            // complete address byte
                            addr_byte_next = {shift_reg[6:0], sda_filt};
                            // check address
                            if (addr_byte_next[7:1] == 7'h1E) begin // 0x3C >> 1 = 0x1E
                                addr_match_next = 1'b1;
                                dir_write_next  = ~addr_byte_next[0]; // 1 = read, 0 = write
                                state_next      = ACK_ADDR;
                            end else begin
                                addr_match_next = 1'b0; // no ack, ignore
                                state_next      = IDLE;
                            end
                            bit_cnt_next = 3'd0;
                        end else begin
                            bit_cnt_next = bit_cnt + 3'd1;
                        end
                    end
                end
                // ----------------------------------------------------
                // Acknowledge address byte
                // ----------------------------------------------------
                ACK_ADDR: begin
                    // drive ack low during SCL low
                    if (~scl_filt) begin
                        sda_o_next = 1'b0;
                    end
                    if (scl_rising) begin
                        sda_o_next = 1'b1; // release after ACK
                        if (addr_match) begin
                            if (dir_write) begin
                                // write direction: expect register pointer next
                                state_next = WRITE_PTR;
                            end else begin
                                // read direction: send first byte now
                                shift_next = read_byte(pointer);
                                bit_cnt_next = 3'd0;
                                state_next = READ_SEND;
                            end
                        end else begin
                            state_next = IDLE;
                        end
                    end
                end
                // ----------------------------------------------------
                // Receive register pointer (first data byte after address)
                // ----------------------------------------------------
                WRITE_PTR: begin
                    if (scl_rising) begin
                        shift_next = {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd7) begin
                            // complete pointer byte
                            pointer_next = {shift_reg[6:0], sda_filt};
                            state_next   = ACK_PTR;
                            bit_cnt_next = 3'd0;
                        end else begin
                            bit_cnt_next = bit_cnt + 3'd1;
                        end
                    end
                end
                ACK_PTR: begin
                    // drive ack low during SCL low
                    if (~scl_filt) begin
                        sda_o_next = 1'b0;
                    end
                    if (scl_rising) begin
                        sda_o_next = 1'b1; // release
                        // proceed to write data bytes
                        state_next = WRITE_DATA;
                    end
                end
                // ----------------------------------------------------
                // Receive data bytes for write transfers
                // ----------------------------------------------------
                WRITE_DATA: begin
                    if (scl_rising) begin
                        shift_next = {shift_reg[6:0], sda_filt};
                        if (bit_cnt == 3'd7) begin
                            // full data byte received
                            state_next = ACK_DATA;
                            bit_cnt_next = 3'd0;
                        end else begin
                            bit_cnt_next = bit_cnt + 3'd1;
                        end
                    end
                end
                ACK_DATA: begin
                    // drive ack low during SCL low
                    if (~scl_filt) begin
                        sda_o_next = 1'b0;
                    end
                    if (scl_rising) begin
                        sda_o_next = 1'b1; // release
                        // write to registers 0..3 if pointer in range
                        if (pointer[7:2] == 6'b0) begin // pointer 0..3
                            unique case (pointer[1:0])
                                2'b00: reg0_next = shift_reg;
                                2'b01: reg1_next = shift_reg;
                                2'b10: reg2_next = shift_reg;
                                2'b11: reg3_next = shift_reg;
                            endcase
                        end
                        // pointer increment (wrap automatically)
                        pointer_next = pointer + 8'd1;
                        // stay in WRITE_DATA for next byte
                        state_next = WRITE_DATA;
                    end
                end
                // ----------------------------------------------------
                // Send a byte during read transfers
                // ----------------------------------------------------
                READ_SEND: begin
                    // drive data bit during SCL low, MSB first
                    if (~scl_filt) begin
                        sda_o_next = shift_reg[7];
                    end
                    if (scl_rising) begin
                        // shift left after master sampled the bit
                        shift_next = {shift_reg[6:0], 1'b0};
                        if (bit_cnt == 3'd7) begin
                            // all 8 bits transmitted, move to wait for master ACK
                            state_next   = READ_WAIT_ACK;
                            bit_cnt_next = 3'd0;
                        end else begin
                            bit_cnt_next = bit_cnt + 3'd1;
                        end
                    end
                end
                // ----------------------------------------------------
                // Wait for master ACK/NACK after a transmitted byte
                // ----------------------------------------------------
                READ_WAIT_ACK: begin
                    // Release line during ACK bit
                    if (~scl_filt) begin
                        sda_o_next = 1'b1;
                    end
                    if (scl_rising) begin
                        // sample master response while SCL high
                        master_ack = ~sda_filt; // ACK = SDA low
                    end
                    if (scl_falling) begin
                        // after the ACK clock pulse finished
                        if (master_ack) begin
                            // master ACKed -> send next byte
                            pointer_next = pointer + 8'd1;
                            shift_next   = read_byte(pointer_next);
                            state_next   = READ_SEND;
                        end else begin
                            // NACK -> stop sending until next START
                            state_next = IDLE;
                        end
                    end
                end
                default: begin
                    state_next = IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Sequential state and register update
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= IDLE;
            addr_byte    <= 8'd0;
            dir_write    <= 1'b0;
            addr_match   <= 1'b0;
            pointer      <= 8'd0;
            shift_reg    <= 8'd0;
            bit_cnt      <= 3'd0;
            reg0_int     <= 8'd0;
            reg1_int     <= 8'd0;
            reg2_int     <= 8'd0;
            reg3_int     <= 8'd0;
            sda_o_reg    <= 1'b1;
        end else begin
            state        <= state_next;
            addr_byte    <= addr_byte_next;
            dir_write    <= dir_write_next;
            addr_match   <= addr_match_next;
            pointer      <= pointer_next;
            shift_reg    <= shift_next;
            bit_cnt      <= bit_cnt_next;
            reg0_int     <= reg0_next;
            reg1_int     <= reg1_next;
            reg2_int     <= reg2_next;
            reg3_int     <= reg3_next;
            sda_o_reg    <= sda_o_next;
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign sda_o   = sda_o_reg;
    assign reg0_o  = reg0_int;
    assign reg1_o  = reg1_int;
    assign reg2_o  = reg2_int;
    assign reg3_o  = reg3_int;

endmodule
