// reverse_bits: Combinational 32-bit bit-reversal.
// Output bit i is driven by input bit (31 - i), so the LSB of num_in
// becomes the MSB of num_out and vice versa.
module reverse_bits (
    input  wire [31:0] num_in,   // 32-bit unsigned input
    output wire [31:0] num_out   // bit-reversed output
);

    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : gen_reverse
            assign num_out[i] = num_in[31 - i];
        end
    endgenerate

endmodule
