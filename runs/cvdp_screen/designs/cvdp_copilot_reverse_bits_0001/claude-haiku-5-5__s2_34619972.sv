// reverse_bits: combinational 32-bit bit-reversal
// The LSB of num_in becomes the MSB of num_out, and so on.
module reverse_bits (
    input  wire [31:0] num_in,   // 32-bit unsigned input
    output wire [31:0] num_out   // bit-reversed output
);

    // Wire each input bit i to output bit (31 - i)
    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : gen_reverse
            assign num_out[i] = num_in[31 - i];
        end
    endgenerate

endmodule
