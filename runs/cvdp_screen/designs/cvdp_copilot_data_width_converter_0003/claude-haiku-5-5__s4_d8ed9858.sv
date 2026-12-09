module data_width_converter (
    input  logic         clk,
    input  logic         reset,          // asynchronous, active-high
    input  logic [31:0]  data_in,
    input  logic         data_valid,
    output logic [127:0] o_data_out,
    output logic         o_data_out_valid
);

    // Holds the first three samples of the current group (oldest in [95:64])
    logic [95:0] data_buf;
    // Counts consecutive valid samples collected (0..3)
    logic [1:0]  count;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            data_buf         <= '0;
            count            <= '0;
            o_data_out       <= '0;
            o_data_out_valid <= 1'b0;
        end
        else begin
            o_data_out_valid <= 1'b0;

            if (data_valid) begin
                if (count == 2'd3) begin
                    // Fourth consecutive valid sample: emit 128-bit word
                    o_data_out       <= {data_buf, data_in};
                    o_data_out_valid <= 1'b1;
                    count            <= '0;
                    data_buf         <= '0;
                end
                else begin
                    // Shift new sample into the aggregation buffer
                    data_buf <= {data_buf[63:0], data_in};
                    count    <= count + 2'd1;
                end
            end
            else begin
                // Gap in the input stream: restart the group
                count    <= '0;
                data_buf <= '0;
            end
        end
    end

endmodule
