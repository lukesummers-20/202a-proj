module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
)(
    input  wire                                   i_bit_in,
    input  wire                                   i_clk,
    input  wire                                   i_ready,
    input  wire                                   i_rst_n,
    output reg  [p_max_set_bit_count_width-1:0]   o_set_bit_count
);

    localparam [p_max_set_bit_count_width-1:0] p_max_count = {p_max_set_bit_count_width{1'b1}};

    // Registered copy of i_ready for rising-edge detection
    reg ready_d;
    // Set on i_ready rising edge; causes the first bit sampled while
    // i_ready is high to be ignored (Assumption 5)
    reg skip_first;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            ready_d         <= 1'b0;
            skip_first      <= 1'b0;
        end else begin
            ready_d <= i_ready;

            if (i_ready && !ready_d) begin
                // i_ready asserted again: reset count and arm first-bit skip
                o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
                skip_first      <= 1'b1;
            end else if (i_ready) begin
                if (skip_first) begin
                    // Ignore the first bit after i_ready goes high
                    skip_first <= 1'b0;
                end else if (i_bit_in && (o_set_bit_count != p_max_count)) begin
                    // Count set bits with saturation
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
            // When i_ready is low, the count holds its value
        end
    end

endmodule
