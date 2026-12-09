// reverse_bits: Combinational 32-bit bit-reversal.
// num_out[i] = num_in[31-i]; the LSB of num_in becomes the MSB of num_out.
module reverse_bits (
    input  wire [31:0] num_in,   // 32-bit unsigned input
    output wire [31:0] num_out   // bit-reversed output
);

    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : g_reverse
            // Route input bit (31-i) to output bit i
            assign num_out[i] = num_in[31 - i];
        end
    endgenerate

endmodule
