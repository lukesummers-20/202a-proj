module secure_read_write_register_bank #(
    parameter p_address_width = 8,       // address width
    parameter p_data_width    = 8,       // data width
    parameter p_unlock_code_0 = 8'hAB,   // unlock code for address 0
    parameter p_unlock_code_1 = 8'hCD    // unlock code for address 1
) (
    input  logic [p_address_width-1:0] i_addr,               // target address
    input  logic [p_data_width-1:0]    i_data_in,            // data to write
    input  logic                       i_read_write_enable,  // 0 = write, 1 = read
    input  logic                       i_capture_pulse,      // clock: operations happen on its rising edge
    input  logic                       i_rst_n,              // asynchronous reset, active low
    output logic [p_data_width-1:0]    o_data_out            // registered read data
);

    // Lock state: locked/unlocked combined with whether a first unlock write is pending
    typedef enum logic [1:0] {
        S_LOCKED         = 2'd0,
        S_LOCKED_ARMED   = 2'd1,
        S_UNLOCKED       = 2'd2,
        S_UNLOCKED_ARMED = 2'd3
    } state_t;

    state_t state;
    state_t next_state;

    logic [p_data_width-1:0] mem [0:(1 << p_address_width) - 1];
    logic [p_data_width-1:0] next_out;

    logic unlocked_now;
    logic armed_now;
    logic is_write;
    logic is_read;
    logic addr_is_0;
    logic addr_is_1;
    logic addr_hi;
    logic code0_ok;
    logic code1_ok;
    logic nl;
    logic np;

    // Decode current state and inputs
    always_comb begin
        unlocked_now = (state == S_UNLOCKED) || (state == S_UNLOCKED_ARMED);
        armed_now    = (state == S_LOCKED_ARMED) || (state == S_UNLOCKED_ARMED);
        is_write     = ~i_read_write_enable;
        is_read      = i_read_write_enable;
        addr_is_0    = (i_addr == 0);
        addr_is_1    = (i_addr == 1);
        addr_hi      = (i_addr >= 2);
        code0_ok     = (i_data_in == p_unlock_code_0);
        code1_ok     = (i_data_in == p_unlock_code_1);
    end

    // Next lock state and pending-sequence flag
    always_comb begin
        nl = 1'b0;
        np = 1'b0;
        if (is_write && addr_is_0) begin
            // Starts (or restarts) a sequence; wrong value locks
            np = 1'b1;
            nl = unlocked_now & code0_ok;
        end else if (is_write && addr_is_1) begin
            // Completes a sequence if pending and correct; wrong value locks
            np = 1'b0;
            nl = code1_ok & (armed_now | unlocked_now);
        end else begin
            // Any other operation cancels a pending sequence, lock state unchanged
            np = 1'b0;
            nl = unlocked_now;
        end

        if (nl && np)       next_state = S_UNLOCKED_ARMED;
        else if (nl)        next_state = S_UNLOCKED;
        else if (np)        next_state = S_LOCKED_ARMED;
        else                next_state = S_LOCKED;
    end

    // Next output value
    always_comb begin
        if (is_read && addr_hi && unlocked_now)
            next_out = mem[i_addr];
        else
            next_out = '0;
    end

    // Control state and registered output (asynchronous reset)
    always_ff @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state      <= S_LOCKED;
            o_data_out <= '0;
        end else begin
            state      <= next_state;
            o_data_out <= next_out;
        end
    end

    // Register bank storage (no reset required)
    always_ff @(posedge i_capture_pulse) begin
        if (is_write && addr_hi && unlocked_now)
            mem[i_addr] <= i_data_in;
    end

endmodule
