module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
) (
    input  wire                                   i_bit_in,
    input  wire                                   i_clk,
    input  wire                                   i_ready,
    input  wire                                   i_rst_n,
    output reg  [p_max_set_bit_count_width-1:0]   o_set_bit_count
);

    // Maximum (saturation) value of the counter
    localparam [p_max_set_bit_count_width-1:0] p_max_count = {p_max_set_bit_count_width{1'b1}};

    // Registered copy of i_ready used for low-to-high edge detection
    reg ready_d;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            ready_d         <= 1'b1;   // Ready already high at reset release is not treated as a new assertion
        end
        else begin
            ready_d <= i_ready;

            if (i_ready) begin
                if (!ready_d) begin
                    // i_ready rose low->high: reset count; the bit sampled on this
                    // edge is the first bit after assertion and is ignored
                    o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
                end
                else if (i_bit_in && (o_set_bit_count != p_max_count)) begin
                    // Count set bits, saturating at the maximum value
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
            // When i_ready is low, the count holds its value
        end
    end

endmodule
