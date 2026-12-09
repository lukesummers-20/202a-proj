module secure_read_write_bus_interface #(
    parameter p_data_width        = 8,
    parameter p_addr_width        = 8,
    parameter [7:0] p_configurable_key = 8'hAA
)(
    input  wire [p_addr_width-1:0] i_addr,
    input  wire [p_data_width-1:0] i_data_in,
    input  wire [7:0]              i_key_in,
    input  wire                    i_read_write_enable,
    input  wire                    i_capture_pulse,
    input  wire                    i_reset_bar,
    output reg  [p_data_width-1:0] o_data_out,
    output reg                     o_error
);

    localparam integer p_depth = (1 << p_addr_width);

    reg [p_data_width-1:0] mem [0:p_depth-1];
    integer idx;

    wire key_match = (i_key_in == p_configurable_key);

    always @(posedge i_capture_pulse or negedge i_reset_bar) begin
        if (!i_reset_bar) begin
            for (idx = 0; idx < p_depth; idx = idx + 1) begin
                mem[idx] <= {p_data_width{1'b0}};
            end
            o_data_out <= {p_data_width{1'b0}};
            o_error    <= 1'b0;
        end else begin
            if (key_match) begin
                o_error <= 1'b0;
                if (i_read_write_enable) begin
                    // Read operation
                    o_data_out <= mem[i_addr];
                end else begin
                    // Write operation
                    mem[i_addr] <= i_data_in;
                    o_data_out  <= {p_data_width{1'b0}};
                end
            end else begin
                // Unauthorized access
                o_error     <= 1'b1;
                o_data_out  <= {p_data_width{1'b0}};
            end
        end
    end

endmodule
