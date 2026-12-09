module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter p_unlock_code_0 = 8'hAB,
    parameter p_unlock_code_1 = 8'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable, // 0: write, 1: read
    input  wire                       i_capture_pulse,     // acts as clock
    input  wire                       i_rst_n,             // async active-low reset
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam [1:0] S_LOCKED   = 2'd0; // waiting for unlock code 0 at address 0
    localparam [1:0] S_HALF     = 2'd1; // code 0 accepted, waiting for code 1 at address 1
    localparam [1:0] S_UNLOCKED = 2'd2; // register bank unlocked

    reg [1:0] r_state;
    reg [p_data_width-1:0] r_mem [0:(1 << p_address_width) - 1];

    integer k;
    initial begin
        for (k = 0; k < (1 << p_address_width); k = k + 1)
            r_mem[k] = {p_data_width{1'b0}};
        o_data_out = {p_data_width{1'b0}};
        r_state    = S_LOCKED;
    end

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_state    <= S_LOCKED;
            o_data_out <= {p_data_width{1'b0}};
        end
        else if (!i_read_write_enable) begin
            // Write operation: default output is 0
            o_data_out <= {p_data_width{1'b0}};

            if (i_addr == {p_address_width{1'b0}}) begin
                // Address 0: must carry unlock code 0
                if (i_data_in == p_unlock_code_0) begin
                    r_mem[i_addr] <= i_data_in;
                    if (r_state == S_UNLOCKED)
                        r_state <= S_UNLOCKED;
                    else
                        r_state <= S_HALF;
                end
                else begin
                    // Wrong code written to address 0: relock
                    r_state <= S_LOCKED;
                end
            end
            else if (i_addr == {{(p_address_width-1){1'b0}}, 1'b1}) begin
                // Address 1: must carry trigger code 1 in proper sequence
                if (i_data_in == p_unlock_code_1) begin
                    r_mem[i_addr] <= i_data_in;
                    if (r_state == S_HALF)
                        r_state <= S_UNLOCKED;
                    else if (r_state == S_UNLOCKED)
                        r_state <= S_UNLOCKED;
                    else
                        r_state <= S_LOCKED; // out-of-sequence code 1
                end
                else begin
                    // Wrong code written to address 1: relock
                    r_state <= S_LOCKED;
                end
            end
            else begin
                // Other addresses: writable only when unlocked
                if (r_state == S_UNLOCKED)
                    r_mem[i_addr] <= i_data_in;
            end
        end
        else begin
            // Read operation
            if ((i_addr != {p_address_width{1'b0}}) &&
                (i_addr != {{(p_address_width-1){1'b0}}, 1'b1}) &&
                (r_state == S_UNLOCKED))
                o_data_out <= r_mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
        end
    end

endmodule
