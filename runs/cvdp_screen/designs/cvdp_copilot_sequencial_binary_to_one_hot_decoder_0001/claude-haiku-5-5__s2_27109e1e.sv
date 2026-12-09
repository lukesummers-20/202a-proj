module binary_to_one_hot_decoder_sequencial #(
    parameter BINARY_WIDTH = 5,
    parameter OUTPUT_WIDTH = 32
) (
    input  wire                     i_clk,
    input  wire                     i_rstb,
    input  wire [BINARY_WIDTH-1:0]  i_binary_in,
    output reg  [OUTPUT_WIDTH-1:0]  o_one_hot_out
);

    // Registered one-hot decode with asynchronous active-low reset.
    // Shifting a OUTPUT_WIDTH-bit '1' by the input value sets exactly one bit.
    // If i_binary_in >= OUTPUT_WIDTH (invalid per constraints), the result is all zeros.
    always @(posedge i_clk or negedge i_rstb) begin
        if (!i_rstb) begin
            o_one_hot_out <= {OUTPUT_WIDTH{1'b0}};
        end else begin
            o_one_hot_out <= ({{(OUTPUT_WIDTH-1){1'b0}}, 1'b1} << i_binary_in);
        end
    end

endmodule
