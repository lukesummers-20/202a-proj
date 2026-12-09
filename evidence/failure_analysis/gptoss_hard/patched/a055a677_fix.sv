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
    // --------------------------------------------------------------------
    // Glitch‑filter for async inputs (ignore pulses ≤4 clk cycles)
    // --------------------------------------------------------------------
    typedef enum logic [3:0] {S_IDLE, S_ADDR, S_ACK_ADDR,
                              S_WRITE_PTR, S_WRITE_DATA,
                              S_READ_TX, S_READ_ACK} state_t;

    // ---------- filtered SCL ----------
    logic scl_sync0, scl_sync1;
    logic scl_filt;                     // filtered version
    logic [2:0] scl_cnt;                 // stable‑time counter
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_sync0 <= 1'b1;
            scl_sync1 <= 1'b1;
            scl_filt  <= 1'b1;
            scl_cnt   <= 3'd0;
        end else begin
            // two‑stage synchroniser
            scl_sync0 <= scl;
            scl_sync1 <= scl_sync0;
            if (scl_sync1 == scl_filt) begin
                // still stable
                if (scl_cnt != 3'd7) scl_cnt <= scl_cnt + 1;
            end else begin
                // possible transition
                if (scl_cnt >= 3'd4) begin
                    scl_filt <= scl_sync1;   // accept transition
                    scl_cnt  <= 3'd0;
                end else begin
                    // ignore glitch
                    scl_cnt <= 3'd0;
                end
            end
        end
    end

    // ---------- filtered SDA ----------
    logic sda_sync0, sda_sync1;
    logic sda_filt;
    logic [2:0] sda_cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_sync0 <= 1'b1;
            sda_sync1 <= 1'b1;
            sda_filt  <= 1'b1;
            sda_cnt   <= 3'd0;
        end else begin
            sda_sync0 <= sda_i;
            sda_sync1 <= sda_sync0;
            if (sda_sync1 == sda_filt) begin
                if (sda_cnt != 3'd7) sda_cnt <= sda_cnt + 1;
            end else begin
                if (sda_cnt >= 3'd4) begin
                    sda_filt <= sda_sync1;
                    sda_cnt  <= 3'd0;
                end else begin
                    sda_cnt <= 3'd0;
                end
            end
        end
    end

    // ---------- edge detection ----------
    logic scl_filt_d, sda_filt_d;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end
    wire scl_rise =  (~scl_filt_d) &  scl_filt;
    wire scl_fall =   (scl_filt_d) & ~scl_filt;
    wire sda_rise =  (~sda_filt_d) &  sda_filt;
    wire sda_fall =   (sda_filt_d) & ~sda_filt;

    // ---------- START / STOP detection ----------
    wire start_cond = scl_filt & sda_fall;   // SDA falls while SCL high
    wire stop_cond  = scl_filt & sda_rise;  // SDA rises while SCL high

    // --------------------------------------------------------------------
    // Registers and state
    // --------------------------------------------------------------------
    logic [7:0]  ptr;               // register pointer
    logic [7:0]  rx_shift;          // shift register for received byte
    logic [2:0]  bit_cnt;           // 0‑7 data bits, 8 = after byte
    logic [7:0]  tx_shift;          // byte to transmit
    logic        dir;                // 0 = write, 1 = read
    logic        addr_match;        // address compare result
    state_t      state, next_state;

    // internal storage for registers 0‑3
    logic [7:0] reg_mem [0:3];

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign reg0_o = reg_mem[0];
    assign reg1_o = reg_mem[1];
    assign reg2_o = reg_mem[2];
    assign reg3_o = reg_mem[3];

    // --------------------------------------------------------------------
    // Helper function : fetch byte to transmit based on pointer
    // --------------------------------------------------------------------
    function automatic logic [7:0] read_byte(input logic [7:0] address);
        case (address[7:0])
            8'd0:   read_byte = reg_mem[0];
            8'd1:   read_byte = reg_mem[1];
            8'd2:   read_byte = reg_mem[2];
            8'd3:   read_byte = reg_mem[3];
            8'd4:   read_byte = reg4_i;
            8'd5:   read_byte = reg5_i;
            8'd6:   read_byte = reg6_i;
            8'd7:   read_byte = reg7_i;
            default: read_byte = 8'h00;
        endcase
    endfunction

    // --------------------------------------------------------------------
    // State transition combinational logic
    // --------------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (start_cond) begin
                    next_state = S_ADDR;
                end
            end
            S_ADDR: begin
                if (bit_cnt == 3'd8 && scl_fall) begin   // after 8 bits, falling edge = ACK start
                    next_state = S_ACK_ADDR;
                end
                if (stop_cond) next_state = S_IDLE;
            end
            S_ACK_ADDR: begin
                if (scl_rise) begin                // ACK bit has been transmitted
                    // decide next state based on direction & address match
                    if (!addr_match) begin
                        next_state = S_IDLE;       // not our address → ignore until next START
                    end else if (dir == 1'b0) begin
                        next_state = S_WRITE_PTR; // write transaction
                    end else begin
                        // read transaction – load first transmit byte
                        next_state = S_READ_TX;
                    end
                end
                if (stop_cond) next_state = S_IDLE;
            end
            S_WRITE_PTR: begin
                if (bit_cnt == 3'd8 && scl_fall) begin
                    next_state = S_ACK_ADDR;       // ack pointer byte
                end
                if (stop_cond) next_state = S_IDLE;
            end
            S_WRITE_DATA: begin
                if (bit_cnt == 3'd8 && scl_fall) begin
                    next_state = S_ACK_ADDR;       // ack data byte
                end
                if (stop_cond) next_state = S_IDLE;
            end
            S_READ_TX: begin
                if (bit_cnt == 3'd8 && scl_fall) begin
                    // after last data bit, release line for master ACK
                    next_state = S_READ_ACK;
                end
                if (stop_cond) next_state = S_IDLE;
            end
            S_READ_ACK: begin
                if (scl_rise) begin
                    // master ACK/NACK sampled
                    if (sda_filt == 1'b0) begin
                        // ACK → continue reading next byte
                        next_state = S_READ_TX;
                    end else begin
                        // NACK → stop sending
                        next_state = S_IDLE;
                    end
                end
                if (stop_cond) next_state = S_IDLE;
            end
            default: next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential part: state register, counters, registers, SDA output
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            ptr        <= 8'd0;
            bit_cnt    <= 3'd0;
            rx_shift   <= 8'd0;
            tx_shift   <= 8'd0;
            dir        <= 1'b0;
            addr_match <= 1'b0;
            // registers 0‑3 retain undefined values per spec
        end else begin
            // default: keep sda_o released unless overridden
            sda_o <= 1'b1;

            // -------------------
            // START handling (asynchronous to state)
            // -------------------
            if (start_cond) begin
                state   <= S_ADDR;
                bit_cnt <= 3'd0;
                rx_shift <= 8'd0;
                // sda_o released
                sda_o   <= 1'b1;
            end

            // -------------------
            // STOP handling
            // -------------------
            if (stop_cond) begin
                state   <= S_IDLE;
                sda_o   <= 1'b1;
            end

            // -------------------
            // Normal state actions
            // -------------------
            case (state)
                S_IDLE: begin
                    // nothing
                end
                S_ADDR: begin
                    if (scl_rise) begin
                        // shift in received bit (MSB first)
                        rx_shift[7 - bit_cnt] <= sda_filt;
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_ACK_ADDR: begin
                    // drive ACK (low) during the 9th clock low phase
                    if (scl_fall) begin
                        if (addr_match) sda_o <= 1'b0; // ACK
                        else          sda_o <= 1'b1; // NACK (release)
                    end
                    if (scl_rise) begin
                        // release after ACK bit
                        sda_o <= 1'b1;
                    end
                end
                S_WRITE_PTR: begin
                    if (scl_rise) begin
                        rx_shift[7 - bit_cnt] <= sda_filt;
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_WRITE_DATA: begin
                    if (scl_rise) begin
                        rx_shift[7 - bit_cnt] <= sda_filt;
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_READ_TX: begin
                    // transmit bits, driven on falling edge
                    if (scl_fall) begin
                        sda_o <= tx_shift[7 - bit_cnt];
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                S_READ_ACK: begin
                    // nothing to drive; just wait for master ACK
                end
                default: ;
            endcase

            // -------------------
            // Transition post‑processing (when leaving a state)
            // -------------------
            // Update state after combinational next_state
            state <= next_state;

            // After address byte received, decode it
            if (state == S_ADDR && bit_cnt == 3'd8 && scl_fall) begin
                // address byte ready in rx_shift
                addr_match <= (rx_shift[7:1] == 7'h3C);
                dir        <= rx_shift[0]; // 0=write, 1=read
            end

            // After pointer byte received and ACKed, load pointer
            if (state == S_WRITE_PTR && bit_cnt == 3'd8 && scl_fall) begin
                ptr      <= rx_shift;
            end

            // After a data byte received (write) and ACKed, possibly store
            if (state == S_WRITE_DATA && bit_cnt == 3'd8 && scl_fall) begin
                // store only for registers 0‑3
                if (ptr[7:0] < 8'd4) begin
                    reg_mem[ptr[1:0]] <= rx_shift;
                end
                ptr <= ptr + 8'd1; // wrap automatically
            end

            // Prepare next transmit byte for read transfers
            if (state == S_READ_TX && bit_cnt == 3'd8 && scl_fall) begin
                // finished sending a byte, pointer already incremented later
            end
            if (state == S_READ_ACK && scl_rise) begin
                // master ACK/NACK sampled; pointer already advanced in transition logic
                // Load next byte if master ACKed
                if (sda_filt == 1'b0) begin // ACK
                    ptr <= ptr + 8'd1;
                    tx_shift <= read_byte(ptr + 8'd1);
                end
            end
            // Load first byte for a read transaction after address ACK
            if (state == S_ACK_ADDR && next_state == S_READ_TX && addr_match && dir) begin
                tx_shift <= read_byte(ptr);
            end
        end
    end

endmodule
