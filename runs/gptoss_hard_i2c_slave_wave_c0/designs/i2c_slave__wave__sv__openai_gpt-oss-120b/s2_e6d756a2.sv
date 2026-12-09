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
    // Glitch filter for SCL and SDA (ignore pulses ≤4 clk cycles)
    // ------------------------------------------------------------
    logic scl_sync0, scl_sync1;
    logic sda_sync0, sda_sync1;

    always_ff @(posedge clk) begin
        scl_sync0 <= scl;
        scl_sync1 <= scl_sync0;
        sda_sync0 <= sda_i;
        sda_sync1 <= sda_sync0;
    end

    // filtered signals
    logic filtered_scl, filtered_sda;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (scl_sync1 == filtered_scl) begin
            scl_cnt <= 3'd0;
        end else begin
            scl_cnt <= scl_cnt + 3'd1;
            if (scl_cnt == 3'd4) filtered_scl <= scl_sync1;
        end

        if (sda_sync1 == filtered_sda) begin
            sda_cnt <= 3'd0;
        end else begin
            sda_cnt <= sda_cnt + 3'd1;
            if (sda_cnt == 3'd4) filtered_sda <= sda_sync1;
        end
    end

    // edge detection
    logic scl_prev, sda_prev;
    always_ff @(posedge clk) begin
        scl_prev <= filtered_scl;
        sda_prev <= filtered_sda;
    end
    wire scl_rising  = (~scl_prev &  filtered_scl);
    wire scl_falling = ( scl_prev & ~filtered_scl);
    wire start_cond  = (filtered_scl &&  sda_prev && !filtered_sda); // SDA falls while SCL high
    wire stop_cond   = (filtered_scl && !sda_prev &&  filtered_sda); // SDA rises while SCL high

    // ------------------------------------------------------------
    // Internal registers and state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        ST_IDLE,
        ST_RECV_ADDR,
        ST_ACK_ADDR,
        ST_RECV_BYTE,
        ST_ACK_BYTE,
        ST_SEND_BYTE,
        ST_WAIT_MASTER_ACK
    } state_t;

    state_t      state, next_state;
    logic [2:0]  bit_cnt;          // counts bits 0..7
    logic [7:0]  shift_reg;        // receive shift register
    logic [7:0]  tx_byte;          // byte to transmit (read)
    logic        rw_dir;           // 0 = write, 1 = read
    logic [7:0]  ptr;              // register pointer
    logic        master_ack;       // sampled ACK from master (0 = ACK)

    // internal read/write registers 0‑3
    logic [7:0]  reg_mem [0:3];

    // assign outputs
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // ------------------------------------------------------------
    // Helper to read current register according to pointer
    // ------------------------------------------------------------
    function logic [7:0] read_reg (input logic [7:0] p);
        case (p[2:0])
            3'd0:   read_reg = reg_mem[0];
            3'd1:   read_reg = reg_mem[1];
            3'd2:   read_reg = reg_mem[2];
            3'd3:   read_reg = reg_mem[3];
            default: begin
                case (p)
                    8'h04: read_reg = reg4_i;
                    8'h05: read_reg = reg5_i;
                    8'h06: read_reg = reg6_i;
                    8'h07: read_reg = reg7_i;
                    default: read_reg = 8'h00;
                endcase
            end
        endcase
    endfunction

    // ------------------------------------------------------------
    // State transition (combinational)
    // ------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            ST_IDLE: begin
                if (start_cond)          next_state = ST_RECV_ADDR;
            end
            ST_RECV_ADDR: begin
                if (bit_cnt == 3'd8 && filtered_scl == 1'b0) // after 8 bits, SCL low for ACK
                    next_state = ST_ACK_ADDR;
                if (stop_cond)          next_state = ST_IDLE;
            end
            ST_ACK_ADDR: begin
                if (scl_rising) begin
                    // after ACK bit period
                    if (rw_dir)         next_state = ST_SEND_BYTE;
                    else                next_state = ST_RECV_BYTE;
                end
                if (stop_cond)          next_state = ST_IDLE;
            end
            ST_RECV_BYTE: begin
                if (bit_cnt == 3'd8 && filtered_scl == 1'b0)
                    next_state = ST_ACK_BYTE;
                if (stop_cond)          next_state = ST_IDLE;
                if (start_cond)         next_state = ST_RECV_ADDR;
            end
            ST_ACK_BYTE: begin
                if (scl_rising) begin
                    // after ACK, stay in RECV_BYTE for next byte
                    next_state = ST_RECV_BYTE;
                end
                if (stop_cond)          next_state = ST_IDLE;
                if (start_cond)         next_state = ST_RECV_ADDR;
            end
            ST_SEND_BYTE: begin
                if (bit_cnt == 3'd8 && filtered_scl == 1'b0)
                    next_state = ST_WAIT_MASTER_ACK;
                if (stop_cond)          next_state = ST_IDLE;
                if (start_cond)         next_state = ST_RECV_ADDR;
            end
            ST_WAIT_MASTER_ACK: begin
                if (scl_rising) begin
                    // master ACK sampled, decide next action
                    if (master_ack == 1'b0) // master ACKed, continue sending
                        next_state = ST_SEND_BYTE;
                    else                     // NACK, wait for STOP or START
                        next_state = ST_IDLE;
                end
                if (stop_cond)          next_state = ST_IDLE;
                if (start_cond)         next_state = ST_RECV_ADDR;
            end
            default: next_state = ST_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= ST_IDLE;
            sda_o      <= 1'b1;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            tx_byte    <= 8'd0;
            rw_dir     <= 1'b0;
            ptr        <= 8'd0;
            master_ack <= 1'b0;
            reg_mem[0] <= 8'd0;
            reg_mem[1] <= 8'd0;
            reg_mem[2] <= 8'd0;
            reg_mem[3] <= 8'd0;
        end else begin
            state <= next_state;

            // default release SDA unless driven below
            if (state != ST_ACK_ADDR && state != ST_ACK_BYTE)
                sda_o <= 1'b1;

            // START resets transaction
            if (start_cond) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
                sda_o     <= 1'b1;
            end

            case (state)
                ST_RECV_ADDR: begin
                    if (scl_rising) begin
                        shift_reg <= {shift_reg[6:0], filtered_sda};
                        bit_cnt   <= bit_cnt + 3'd1;
                    end
                end
                ST_ACK_ADDR: begin
                    // drive ACK low if addressed
                    if (shift_reg[7:1] == 7'h3C) begin
                        sda_o  <= 1'b0; // ACK
                        rw_dir <= shift_reg[0]; // 0=write,1=read
                    end else begin
                        // not our address: release line, go idle next cycle
                        sda_o  <= 1'b1;
                    end
                end
                ST_RECV_BYTE: begin
                    if (scl_rising) begin
                        shift_reg <= {shift_reg[6:0], filtered_sda};
                        bit_cnt   <= bit_cnt + 3'd1;
                    end
                end
                ST_ACK_BYTE: begin
                    // ACK after receiving a data byte
                    sda_o <= 1'b0; // ACK low
                    // process received byte on rising edge (already captured in shift_reg)
                    if (scl_rising) begin
                        // first byte after address is pointer
                        if (ptr == 8'd0 && rw_dir == 1'b0 && shift_reg[7:0] != shift_reg) begin
                            // no special detection needed – we treat first byte as pointer
                        end
                        // Pointer handling:
                        if (state == ST_ACK_BYTE) begin
                            // write handling
                            if (ptr == 8'd0 && !rw_dir) begin
                                // pointer byte (first after address)
                                ptr <= shift_reg;
                            end else begin
                                // data byte
                                case (ptr[2:0])
                                    3'd0: reg_mem[0] <= shift_reg;
                                    3'd1: reg_mem[1] <= shift_reg;
                                    3'd2: reg_mem[2] <= shift_reg;
                                    3'd3: reg_mem[3] <= shift_reg;
                                    default: ; // ignore writes to read‑only or out‑of‑range regs
                                endcase
                                ptr <= ptr + 8'd1; // wrap automatically
                            end
                        end
                    end
                end
                ST_SEND_BYTE: begin
                    // drive data bits while SCL is low
                    if (scl_falling) begin
                        sda_o <= tx_byte[7 - bit_cnt];
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
                ST_WAIT_MASTER_ACK: begin
                    // release SDA for master ACK period
                    if (scl_rising) begin
                        master_ack <= filtered_sda; // 0 = ACK, 1 = NACK
                        // increment pointer regardless of ACK/NACK
                        ptr <= ptr + 8'd1;
                        // prepare next byte to send if master ACKed
                        if (filtered_sda == 1'b0) begin
                            tx_byte <= read_reg(ptr);
                            bit_cnt <= 3'd0;
                        end
                    end
                end
                default: ; // nothing
            endcase

            // Load first transmit byte after address ACK (read direction)
            if (state == ST_ACK_ADDR && rw_dir && shift_reg[7:1] == 7'h3C) begin
                tx_byte <= read_reg(ptr);
                bit_cnt <= 3'd0;
            end
        end
    end
endmodule
