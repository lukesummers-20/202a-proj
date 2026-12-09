module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  wire                                 i_bit_in,        // serial bit stream
    input  wire                                 i_clk,           // clock
    input  wire                                 i_ready,         // 1 while the stream is being counted
    input  wire                                 i_rst_n,         // active-low asynchronous reset
    output reg  [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);
