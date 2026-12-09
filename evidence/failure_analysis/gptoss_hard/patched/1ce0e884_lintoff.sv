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
    // --------------------------------------------------------------
    //  Glitch‑filtered SCL and SDA
    // --------------------------------------------------------------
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

    // debounce: change only after 5 stable cycles
    localparam int FILTER_CNT = 4; // count of mismatched cycles before accepting change

    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_filt, sda_filt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt <= 1'b1;
            scl_cnt  <= 3'd0;
        end else if (scl_sync_1 == scl_filt) begin
            scl_cnt <= 3'd0;
        end else begin
            if (scl_cnt == FILTER_CNT) begin
                scl_filt <= scl_sync_1;
                scl_cnt  <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sda_filt <= 1'b1;
            sda_cnt  <= 3'd0;
        end else if (sda_sync_1 == sda_filt) begin
            sda_cnt <= 3'd0;
        end else begin
            if (sda_cnt == FILTER_CNT) begin
                sda_filt <= sda_sync_1;
                sda_cnt  <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // --------------------------------------------------------------
    //  Edge detection on filtered signals
    // --------------------------------------------------------------
    logic scl_filt_last, sda_filt_last;
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_filt_last <= 1'b1;
            sda_filt_last <= 1'b1;
        end else begin
            scl_filt_last <= scl_filt;
            sda_filt_last <= sda_filt;
        end
    end

    wire scl_rising = ( scl_filt && !scl_filt_last );
    wire scl_falling = ( !scl_filt && scl_filt_last );
    wire sda_rising = ( sda_filt && !sda_filt_last );
    wire sda_falling = ( !sda_filt && sda_filt_last );

    // START = SDA falls while SCL high
    // STOP  = SDA rises while SCL high
    wire start_cond = sda_falling && scl_filt;
    wire stop_cond  = sda_rising  && scl_filt;

    // --------------------------------------------------------------
    //  FSM definitions
    // --------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_ACK_ADDR,
        S_WR_PTR,
        S_ACK_PTR,
        S_WR_DATA,
        S_ACK_DATA,
        S_RD_PREP,
        S_RD_SEND,
        S_RD_ACK_CHECK,
        S_IGNORE
    } state_t;

    typedef enum logic [1:0] {
        BT_NONE,
        BT_ADDR,
        BT_PTR,
        BT_DATA
    } byte_type_t;

    // --------------------------------------------------------------
    //  Registers
    // --------------------------------------------------------------
    state_t        state, next_state;
    byte_type_t    cur_byte_type, next_byte_type;

    logic [7:0]    shift_reg;          // used for both Rx and Tx
    logic [7:0]    recv_byte;          // holds completed received byte
    logic [3:0]    bit_cnt;            // 0..8 ; 8 = ACK bit period
    logic [7:0]    pointer;            // register pointer
    logic [7:0]    reg0, reg1, reg2, reg3; // readable/writable registers

    // --------------------------------------------------------------
    //  Output assignments
    // --------------------------------------------------------------
    assign reg0_o = reg0;
    assign reg1_o = reg1;
    assign reg2_o = reg2;
    assign reg3_o = reg3;

    // --------------------------------------------------------------
    //  Next‑state combinational logic
    // --------------------------------------------------------------
    always_comb begin
        // default values
        next_state      = state;
        next_byte_type  = BT_NONE;

        // default shift register handling
        // (no change)

        case (state)
            S_IDLE: begin
                if (start_cond) begin
                    next_state     = S_ADDR;
                    bit_cnt        = 4'd0;
                end
            end
            S_ADDR: begin
                if (scl_rising) begin
                    shift_reg = {shift_reg[6:0], sda_filt};
                    bit_cnt   = bit_cnt + 4'd1;
                    if (bit_cnt == 4'd7) begin
                        recv_byte      = {shift_reg[6:0], sda_filt};
                        next_state     = S_ACK_ADDR;
                        cur_byte_type  = BT_ADDR;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
            end
            S_ACK_ADDR: begin
                // drive ACK low (handled in sda_o logic)
                if (scl_rising) begin
                    // evaluate address
                    if (recv_byte[7:1] == 7'h3C) begin
                        if (recv_byte[0] == 1'b0) begin   // write direction
                            next_state = S_WR_PTR;
                        end else begin                    // read direction
                            next_state = S_RD_PREP;
                        end
                    end else begin
                        next_state = S_IGNORE;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    // restart new transaction
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_WR_PTR: begin
                if (scl_rising) begin
                    shift_reg = {shift_reg[6:0], sda_filt};
                    bit_cnt   = bit_cnt + 4'd1;
                    if (bit_cnt == 4'd7) begin
                        recv_byte      = {shift_reg[6:0], sda_filt};
                        next_state     = S_ACK_PTR;
                        cur_byte_type  = BT_PTR;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_ACK_PTR: begin
                // drive ACK low
                if (scl_rising) begin
                    pointer    = recv_byte;
                    next_state = S_WR_DATA;
                    bit_cnt    = 4'd0;
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_WR_DATA: begin
                if (scl_rising) begin
                    shift_reg = {shift_reg[6:0], sda_filt};
                    bit_cnt   = bit_cnt + 4'd1;
                    if (bit_cnt == 4'd7) begin
                        recv_byte      = {shift_reg[6:0], sda_filt};
                        next_state     = S_ACK_DATA;
                        cur_byte_type  = BT_DATA;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_ACK_DATA: begin
                // drive ACK low
                if (scl_rising) begin
                    // write to registers 0..3 if pointer in range
                    if (pointer[7:0] <= 8'd3) begin
                        case (pointer[7:0])
                            8'd0: reg0 <= recv_byte;
                            8'd1: reg1 <= recv_byte;
                            8'd2: reg2 <= recv_byte;
                            8'd3: reg3 <= recv_byte;
                        endcase
                    end
                    pointer <= pointer + 8'd1; // wrap automatically
                    next_state <= S_WR_DATA;
                    bit_cnt    <= 4'd0;
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_RD_PREP: begin
                // load shift_reg with data addressed by pointer
                case (pointer[7:0])
                    8'd0: shift_reg = reg0;
                    8'd1: shift_reg = reg1;
                    8'd2: shift_reg = reg2;
                    8'd3: shift_reg = reg3;
                    8'd4: shift_reg = reg4_i;
                    8'd5: shift_reg = reg5_i;
                    8'd6: shift_reg = reg6_i;
                    8'd7: shift_reg = reg7_i;
                    default: shift_reg = 8'd0;
                endcase
                bit_cnt    = 4'd0;
                next_state = S_RD_SEND;
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_RD_SEND: begin
                // data bits are driven by sda_o logic (next_state does not change here)
                if (scl_rising) begin
                    bit_cnt = bit_cnt + 4'd1;
                    if (bit_cnt == 4'd7) begin
                        next_state = S_RD_ACK_CHECK;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_RD_ACK_CHECK: begin
                // master ACK bit: we release SDA, then sample on rising edge
                if (scl_rising) begin
                    if (sda_filt == 1'b0) begin // master ACKed
                        pointer    = pointer + 8'd1;
                        next_state = S_RD_PREP;
                    end else begin               // NACK
                        next_state = S_IDLE;
                    end
                end
                if (stop_cond) begin
                    next_state = S_IDLE;
                end
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            S_IGNORE: begin
                // do not drive SDA, just wait for next START
                if (start_cond) begin
                    next_state = S_ADDR;
                    bit_cnt    = 4'd0;
                end
            end
            default: begin
                next_state = S_IDLE;
            end
        endcase
    end

    // --------------------------------------------------------------
    //  Sequential state register update
    // --------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            state          <= S_IDLE;
            cur_byte_type  <= BT_NONE;
            shift_reg      <= 8'd0;
            recv_byte      <= 8'd0;
            bit_cnt        <= 4'd0;
            pointer        <= 8'd0;
            reg0           <= 8'd0;
            reg1           <= 8'd0;
            reg2           <= 8'd0;
            reg3           <= 8'd0;
        end else begin
            state         <= next_state;
            cur_byte_type <= next_byte_type;
            // shift_reg and recv_byte are updated in combinational block through assignments
            // (they are implicitly held via blocking assignments there)
        end
    end

    // --------------------------------------------------------------
    //  SDA output driver (only change when SCL low)
    // --------------------------------------------------------------
    logic sda_o_next;
    always_comb begin
        // default release
        sda_o_next = 1'b1;
        case (state)
            S_ACK_ADDR,
            S_ACK_PTR,
            S_ACK_DATA: begin
                // drive ACK low
                sda_o_next = 1'b0;
            end
            S_RD_SEND: begin
                // drive data bits during low phase
                if (bit_cnt < 4'd8) begin
                    sda_o_next = shift_reg[7 - bit_cnt];
                end else begin
                    sda_o_next = 1'b1; // ACK bit (release)
                end
            end
            default: begin
                sda_o_next = 1'b1; // release line
            end
        endcase
    end

    // Register update only when SCL is low (per timing rule)
    always_ff @(posedge clk) begin
        if (rst) begin
            sda_o <= 1'b1;
        end else if (!scl_filt) begin
            sda_o <= sda_o_next;
        end
    end

endmodule
