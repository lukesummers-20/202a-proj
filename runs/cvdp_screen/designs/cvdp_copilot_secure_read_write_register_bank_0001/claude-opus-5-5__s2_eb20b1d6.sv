module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter p_unlock_code_0 = 8'hAB,
    parameter p_unlock_code_1 = 8'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable,
    input  wire                       i_capture_pulse,
    input  wire                       i_rst_n,
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam DEPTH = (1 << p_address_width);

    localparam [1:0] S_LOCKED   = 2'd0,
                     S_GOT0     = 2'd1,
                     S_UNLOCKED = 2'd2;

    reg [1:0] r_state;
    reg [p_data_width-1:0] r_mem [0:DEPTH-1];

    wire w_is_addr0 = (i_addr == {p_address_width{1'b0}});
    wire w_is_addr1 = (i_addr == {{(p_address_width-1){1'b0}}, 1'b1});
    wire w_unlocked = (r_state == S_UNLOCKED);

    // Unlock state machine
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_state <= S_LOCKED;
        end else begin
            if (!i_read_write_enable) begin
                // write operation
                if (w_is_addr0) begin
                    if (i_data_in == p_unlock_code_0)
                        r_state <= S_GOT0;
                    else
                        r_state <= S_LOCKED;
                end else if (w_is_addr1) begin
                    if ((r_state == S_GOT0) && (i_data_in == p_unlock_code_1))
                        r_state <= S_UNLOCKED;
                    else
                        r_state <= S_LOCKED;
                end else begin
                    // write to other address: sequence must be consecutive
                    if (r_state == S_GOT0)
                        r_state <= S_LOCKED;
                end
            end else begin
                // read operation breaks an in-progress unlock sequence
                if (r_state == S_GOT0)
                    r_state <= S_LOCKED;
            end
        end
    end

    // Register bank write
    always @(posedge i_capture_pulse) begin
        if (!i_read_write_enable) begin
            if (w_is_addr0 || w_is_addr1)
                r_mem[i_addr] <= i_data_in;
            else if (w_unlocked)
                r_mem[i_addr] <= i_data_in;
        end
    end

    // Read output
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (i_read_write_enable && w_unlocked && !w_is_addr0 && !w_is_addr1)
                o_data_out <= r_mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
        end
    end

endmodule
