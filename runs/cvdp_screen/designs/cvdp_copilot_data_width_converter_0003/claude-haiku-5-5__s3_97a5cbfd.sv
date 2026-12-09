module data_width_converter (
    input  wire         clk,
    input  wire         reset,            // asynchronous, active-high
    input  wire [31:0]  data_in,
    input  wire         data_valid,
    output reg  [127:0] o_data_out,
    output reg          o_data_out_valid
);

    // Number of valid samples collected so far in the current group (0..3)
    reg [1:0]   count;
    // Holds the first three samples of the current group (s0 in [95:64], s1 in [63:32], s2 in [31:0])
    reg [95:0]  partial_buf;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            count             <= 2'd0;
            partial_buf       <= 96'd0;
            o_data_out        <= 128'd0;
            o_data_out_valid  <= 1'b0;
        end
        else begin
            // Output valid is a one-cycle pulse by default
            o_data_out_valid <= 1'b0;

            if (data_valid) begin
                if (count == 2'd3) begin
                    // Fourth consecutive valid sample: emit 128-bit word
                    // First sample is in the MSBs, fourth in the LSBs
                    o_data_out       <= {partial_buf, data_in};
                    o_data_out_valid <= 1'b1;
                    count            <= 2'd0;
                end
                else begin
                    // Shift new sample into the aggregation buffer
                    partial_buf <= {partial_buf[63:0], data_in};
                    count       <= count + 2'd1;
                end
            end
            else begin
                // Non-valid cycle breaks the run of consecutive valid inputs;
                // discard any incomplete group and wait for new valid data
                count <= 2'd0;
            end
        end
    end

endmodule
