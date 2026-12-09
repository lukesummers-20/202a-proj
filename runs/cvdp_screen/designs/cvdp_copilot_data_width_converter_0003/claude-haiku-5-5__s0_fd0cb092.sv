module data_width_converter (
    input  wire         clk,
    input  wire         reset,          // asynchronous, active-high
    input  wire [31:0]  data_in,
    input  wire         data_valid,
    output reg  [127:0] o_data_out,
    output reg          o_data_out_valid
);

    // Partial aggregation buffer holding up to three 32-bit words
    reg [95:0] agg_buf;
    // Number of consecutive valid words currently held (0..3)
    reg [1:0]  count;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            agg_buf          <= 96'd0;
            count            <= 2'd0;
            o_data_out       <= 128'd0;
            o_data_out_valid <= 1'b0;
        end else begin
            // Valid pulses only last one cycle
            o_data_out_valid <= 1'b0;

            if (data_valid) begin
                if (count == 2'd3) begin
                    // Fourth consecutive valid word: emit concatenated result
                    // First received word is in the MSBs
                    o_data_out       <= {agg_buf, data_in};
                    o_data_out_valid <= 1'b1;
                    count            <= 2'd0;
                    agg_buf          <= 96'd0;
                end else begin
                    // Shift new word into the aggregation buffer
                    agg_buf <= {agg_buf[63:0], data_in};
                    count   <= count + 2'd1;
                end
            end else begin
                // Invalid input breaks the run of consecutive valid words;
                // discard any partial aggregation
                count   <= 2'd0;
                agg_buf <= 96'd0;
            end
        end
    end

endmodule
