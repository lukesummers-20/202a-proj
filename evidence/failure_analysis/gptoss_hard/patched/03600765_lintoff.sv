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
    // -----------------------------------------------------------------
    //  Glitch filter for asynchronous inputs (ignore pulses ≤4 clk cycles)
    // -----------------------------------------------------------------
    typedef enum logic [2:0] {STABLE, COUNTING} filter_state_t;

    // ---------- SCL filter ----------
    logic        scl_filt;
    filter_state_t scl_f_state;
    logic [2:0]  scl_cnt;

    // ---------- SDA filter ----------
    logic        sda_filt;
    filter_state_t sda_f_state;
    logic [2:0]  sda_cnt;

    // Synchronise and filter
    always_ff @(posedge clk) begin : FILTER
        if (rst) begin
            scl_filt   <= 1'b1;
            scl_f_state<= STABLE;
            scl_cnt    <= 3'd0;
            sda_filt   <= 1'b1;
            sda_f_state<= STABLE;
            sda_cnt    <= 3'd0;
        end else begin
            // SCL
            if (scl == scl_filt) begin
                case (scl_f_state)
                    STABLE:  scl_f_state <= STABLE;
                    COUNTING: if (scl_cnt == 3'd5) begin
                                 scl_filt   <= scl;
                                 scl_f_state<= STABLE;
                              end else scl_cnt <= scl_cnt + 3'd1;
                endcase
            end else begin
                scl_cnt    <= 3'd0;
                scl_f_state<= COUNTING;
            end
            // SDA
            if (sda_i == sda_filt) begin
                case (sda_f_state)
                    STABLE:  sda_f_state <= STABLE;
                    COUNTING: if (sda_cnt == 3'd5) begin
                                 sda_filt   <= sda_i;
                                 sda_f_state<= STABLE;
                              end else sda_cnt <= sda_cnt + 3'd1;
                endcase
            end else begin
                sda_cnt    <= 3'd0;
                sda_f_state<= COUNTING;
            end
        end
    end

    // Edge detection on filtered signals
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

    wire scl_rising  = (~scl_filt_d) & scl_filt;
    wire scl_falling =  scl_filt_d  & (~scl_filt);
    wire start_cond  = (scl_filt) && (sda_filt_d) && (~sda_filt); // falling SDA while SCL high
    wire stop_cond   = (scl_filt) && (~sda_filt_d) && (sda_filt); // rising SDA while SCL high

    // -----------------------------------------------------------------
    //  Registers and internal state
    // -----------------------------------------------------------------
    typedef enum logic [4:0] {
        S_IDLE,
        S_ADDR,               // receiving address byte
        S_ACK_ADDR_LOW,       // drive ACK low (first falling edge)
        S_ACK_ADDR_WAIT,      // wait for rising edge after ACK
        S_ACK_ADDR_REL,       // release line on next falling edge
        S_RECEIVE_PTR,        // receive pointer byte (write direction)
        S_ACK_PTR_LOW,
        S_ACK_PTR_WAIT,
        S_ACK_PTR_REL,
        S_WRITE_BYTE,        // receive data byte
        S_ACK_WR_LOW,
        S_ACK_WR_WAIT,
        S_ACK_WR_REL,
        S_READ_PREP,          // load byte to send
        S_READ_BIT,           // drive a data bit
        S_READ_BIT_WAIT,      // wait for master to sample (rising edge)
        S_ACK_READ_WAIT,      // master ack bit (slave releases line)
        S_ACK_READ_SAMPLE,    // sample master's ACK/NACK
        S_IGNORE              // ignore until next START
    } state_t;

    state_t   cur_state, nxt_state;

    logic [7:0] rx_shift;          // received byte shift register
    logic [7:0] tx_shift;          // byte to transmit
    logic [2:0] bit_cnt;           // counts bits 7..0
    logic [7:0] ptr;               // register pointer
    logic       rw_dir;            // 0 = write, 1 = read
    logic [7:0] addr_byte;        // captured address byte
    logic       addr_match;       // address matches 0x3C

    // Internal storage for registers 0‑3
    logic [7:0] reg0, reg1, reg2, reg3;

    // -----------------------------------------------------------------
    //  Helper functions
    // -----------------------------------------------------------------
    function automatic logic [7:0] read_from_address(input logic [7:0] a);
        case (a)
            8'h00: read_from_address = reg0;
            8'h01: read_from_address = reg1;
            8'h02: read_from_address = reg2;
            8'h03: read_from_address = reg3;
            8'h04: read_from_address = reg4_i;
            8'h05: read_from_address = reg5_i;
            8'h06: read_from_address = reg6_i;
            8'h07: read_from_address = reg7_i;
            default: read_from_address = 8'h00;
        endcase
    endfunction

    function automatic void write_to_address(input logic [7:0] a, input logic [7:0] d);
        case (a)
            8'h00: reg0 = d;
            8'h01: reg1 = d;
            8'h02: reg2 = d;
            8'h03: reg3 = d;
            default: ; // ignore writes to read‑only or out‑of‑range
        endcase
    endfunction

    // -----------------------------------------------------------------
    //  State transition combinational logic
    // -----------------------------------------------------------------
    always_comb begin : STATE_NEXT
        nxt_state = cur_state;
        // default: stay in same state
        case (cur_state)
            S_IDLE: begin
                if (start_cond) nxt_state = S_ADDR;
            end
            S_ADDR: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) nxt_state = S_ACK_ADDR_LOW;
                end
                if (stop_cond) nxt_state = S_IDLE;
                if (start_cond) nxt_state = S_ADDR; // restart address reception
            end
            S_ACK_ADDR_LOW: begin
                if (scl_falling) nxt_state = S_ACK_ADDR_WAIT;
            end
            S_ACK_ADDR_WAIT: begin
                if (scl_rising) nxt_state = S_ACK_ADDR_REL;
            end
            S_ACK_ADDR_REL: begin
                if (scl_falling) nxt_state = (addr_match) ?
                                         (rw_dir ? S_READ_PREP : S_RECEIVE_PTR) :
                                         S_IGNORE;
            end
            S_RECEIVE_PTR: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) nxt_state = S_ACK_PTR_LOW;
                end
                if (stop_cond) nxt_state = S_IDLE;
                if (start_cond) nxt_state = S_ADDR;
            end
            S_ACK_PTR_LOW: begin
                if (scl_falling) nxt_state = S_ACK_PTR_WAIT;
            end
            S_ACK_PTR_WAIT: begin
                if (scl_rising) nxt_state = S_ACK_PTR_REL;
            end
            S_ACK_PTR_REL: begin
                if (scl_falling) nxt_state = S_WRITE_BYTE;
            end
            S_WRITE_BYTE: begin
                if (scl_rising) begin
                    if (bit_cnt == 3'd0) nxt_state = S_ACK_WR_LOW;
                end
                if (stop_cond) nxt_state = S_IDLE;
                if (start_cond) nxt_state = S_ADDR;
            end
            S_ACK_WR_LOW: begin
                if (scl_falling) nxt_state = S_ACK_WR_WAIT;
            end
            S_ACK_WR_WAIT: begin
                if (scl_rising) nxt_state = S_ACK_WR_REL;
            end
            S_ACK_WR_REL: begin
                if (scl_falling) nxt_state = S_WRITE_BYTE; // more data possible
            end
            S_READ_PREP: begin
                // load byte to transmit, start sending bits
                nxt_state = S_READ_BIT;
            end
            S_READ_BIT: begin
                if (scl_falling) begin
                    if (bit_cnt == 3'd0) nxt_state = S_ACK_READ_WAIT;
                end
                if (stop_cond) nxt_state = S_IDLE;
                if (start_cond) nxt_state = S_ADDR;
            end
            S_ACK_READ_WAIT: begin
                // master drives ACK bit; slave must release line during this low phase
                // we keep sda_o high; just wait for rising edge to sample
                if (scl_rising) nxt_state = S_ACK_READ_SAMPLE;
            end
            S_ACK_READ_SAMPLE: begin
                // sample master ACK (0 = ACK, 1 = NACK)
                if (sda_filt == 1'b0) begin // ACK
                    nxt_state = S_READ_PREP; // next byte
                end else begin // NACK
                    nxt_state = S_IDLE; // wait for STOP/START
                end
            end
            S_IGNORE: begin
                if (start_cond) nxt_state = S_ADDR;
                if (stop_cond) nxt_state = S_IDLE;
            end
            default: nxt_state = S_IDLE;
        endcase
    end

    // -----------------------------------------------------------------
    //  Sequential logic (state, counters, registers, SDA output)
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            cur_state   <= S_IDLE;
            sda_o       <= 1'b1;
            bit_cnt     <= 3'd7;
            rx_shift    <= 8'd0;
            tx_shift    <= 8'd0;
            ptr         <= 8'd0;
            rw_dir      <= 1'b0;
            addr_match  <= 1'b0;
            addr_byte   <= 8'd0;
            // registers default (unspecified – zero is safe for synthesis)
            reg0        <= 8'd0;
            reg1        <= 8'd0;
            reg2        <= 8'd0;
            reg3        <= 8'd0;
        end else begin
            cur_state <= nxt_state;

            // ---- START / STOP handling (asynchronous to state machine) ----
            if (start_cond) begin
                sda_o   <= 1'b1; // release line immediately
                bit_cnt <= 3'd7;
                rx_shift<= 8'd0;
            end
            if (stop_cond) begin
                sda_o   <= 1'b1; // release line
            end

            // ----------------- State specific actions -----------------
            case (cur_state)
                S_ADDR: begin
                    if (scl_rising) begin
                        rx_shift <= {rx_shift[6:0], sda_filt};
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 3'd1;
                        else begin
                            // finished address byte
                            addr_byte  <= {rx_shift[6:0], sda_filt};
                            addr_match <= (addr_byte[7:1] == 7'h3C);
                            rw_dir     <= addr_byte[0];
                        end
                    end
                end
                S_ACK_ADDR_LOW: begin
                    if (scl_falling) begin
                        sda_o <= addr_match ? 1'b0 : 1'b1; // drive ACK only if address matches
                    end
                end
                S_ACK_ADDR_WAIT: begin
                    // nothing, just wait for rising edge
                end
                S_ACK_ADDR_REL: begin
                    // release line on next falling edge (handled in next state)
                end
                S_RECEIVE_PTR: begin
                    if (scl_rising) begin
                        rx_shift <= {rx_shift[6:0], sda_filt};
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 3'd1;
                        else begin
                            ptr <= {rx_shift[6:0], sda_filt};
                        end
                    end
                end
                S_ACK_PTR_LOW: begin
                    if (scl_falling) sda_o <= 1'b0; // ACK
                end
                S_ACK_PTR_WAIT: begin
                    // wait
                end
                S_ACK_PTR_REL: begin
                    // release on next falling edge (handled below)
                end
                S_WRITE_BYTE: begin
                    if (scl_rising) begin
                        rx_shift <= {rx_shift[6:0], sda_filt};
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 3'd1;
                        else begin
                            // whole byte received
                            write_to_address(ptr, {rx_shift[6:0], sda_filt});
                            // update outputs immediately (required timing)
                            {reg0_o,reg1_o,reg2_o,reg3_o} <= {reg0,reg1,reg2,reg3};
                            ptr <= ptr + 8'd1;
                        end
                    end
                end
                S_ACK_WR_LOW: begin
                    if (scl_falling) sda_o <= 1'b0; // ACK
                end
                S_ACK_WR_WAIT: begin
                    // wait
                end
                S_ACK_WR_REL: begin
                    // release on next falling edge (handled below)
                end
                S_READ_PREP: begin
                    tx_shift <= read_from_address(ptr);
                    ptr      <= ptr + 8'd1;
                    bit_cnt  <= 3'd7;
                end
                S_READ_BIT: begin
                    if (scl_falling) begin
                        sda_o <= tx_shift[7]; // drive current MSB
                        tx_shift <= {tx_shift[6:0],1'b0};
                        if (bit_cnt != 3'd0) bit_cnt <= bit_cnt - 3'd1;
                    end
                end
                S_ACK_READ_WAIT: begin
                    // keep sda_o released (1) during master's ACK bit
                    sda_o <= 1'b1;
                end
                S_ACK_READ_SAMPLE: begin
                    // nothing – sampling occurs in next state transition logic
                end
                S_ACK_ADDR_REL,
                S_ACK_PTR_REL,
                S_ACK_WR_REL: begin
                    if (scl_falling) sda_o <= 1'b1; // release line after ACK pulse
                end
                S_IGNORE: begin
                    // ignore everything, keep sda_o released
                    sda_o <= 1'b1;
                end
                default: begin
                    // default keep line released
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

    // -----------------------------------------------------------------
    //  Drive output ports
    // -----------------------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

endmodule
