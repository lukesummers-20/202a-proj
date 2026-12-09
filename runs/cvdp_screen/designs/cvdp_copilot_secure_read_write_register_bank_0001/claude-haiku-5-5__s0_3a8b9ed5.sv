module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter [p_data_width-1:0] p_unlock_code_0 = 'hAB,
    parameter [p_data_width-1:0] p_unlock_code_1 = 'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable, // 0: write, 1: read
    input  wire                       i_capture_pulse,     // acts as clock
    input  wire                       i_rst_n,             // async active-low reset
    output reg  [p_data_width-1:0]    o_data_out
);

    // Unlock state machine encoding
    localparam [1:0] ST_LOCKED = 2'd0; // no valid unlock progress
    localparam [1:0] ST_HALF   = 2'd1; // code 0 written correctly to address 0
    localparam [1:0] ST_OPEN   = 2'd2; // register bank unlocked

    reg [p_data_width-1:0] mem [0:(1<<p_address_width)-1];
    reg [1:0] state;

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state      <= ST_LOCKED;
            o_data_out <= {p_data_width{1'b0}};
        end
        else if (!i_read_write_enable) begin
            // Write operation: output defaults to 0
            o_data_out <= {p_data_width{1'b0}};

            if (i_addr == {p_address_width{1'b0}}) begin
                // Address 0: write-only, always accepted into storage
                mem[0] <= i_data_in;
                if (i_data_in == p_unlock_code_0)
                    state <= (state == ST_OPEN) ? ST_OPEN : ST_HALF;
                else
                    state <= ST_LOCKED;
            end
            else if (i_addr == {{(p_address_width-1){1'b0}}, 1'b1}) begin
                // Address 1: write-only, always accepted into storage
                mem[1] <= i_data_in;
                if ((i_data_in == p_unlock_code_1) && (state != ST_LOCKED))
                    state <= ST_OPEN;
                else
                    state <= ST_LOCKED;
            end
            else begin
                // Other addresses: writable only when unlocked
                if (state == ST_OPEN)
                    mem[i_addr] <= i_data_in;
                // state unchanged
            end
        end
        else begin
            // Read operation
            if ((state == ST_OPEN) && (i_addr > 1))
                o_data_out <= mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
            // reads do not change unlock state
        end
    end

endmodule
