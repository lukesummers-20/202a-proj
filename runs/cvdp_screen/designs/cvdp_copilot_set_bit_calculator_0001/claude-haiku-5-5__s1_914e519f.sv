module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
) (
    input  wire                                 i_bit_in,
    input  wire                                 i_clk,
    input  wire                                 i_ready,
    input  wire                                 i_rst_n,
    output reg  [p_max_set_bit_count_width-1:0] o_set_bit_count
);

    // Registered copy of i_ready used to detect its rising edge
    reg ready_d;

    localparam [p_max_set_bit_count_width-1:0] MAX_COUNT = {p_max_set_bit_count_width{1'b1}};

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            ready_d         <= 1'b0;
        end else begin
            ready_d <= i_ready;

            if (i_ready && !ready_d) begin
                // Rising edge of i_ready: reset count and ignore the first
                // bit sampled while i_ready is high (Assumption 5).
                o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            end else if (i_ready) begin
                // Count set bits with saturation
                if (i_bit_in && (o_set_bit_count != MAX_COUNT))
                    o_set_bit_count <= o_set_bit_count + 1'b1;
            end
            // When i_ready is low, the count holds its value.
        end
    end

endmodule
