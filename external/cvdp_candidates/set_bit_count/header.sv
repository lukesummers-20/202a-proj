module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  logic                                 i_bit_in,        // serial bit stream
    input  logic                                 i_clk,           // clock
    input  logic                                 i_ready,         // 1 while the stream is being counted
    input  logic                                 i_rst_n,         // active-low asynchronous reset
    output logic [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);
