// reverse_bits: Combinational 32-bit bit-reversal.
// num_out[i] = num_in[31-i]; LSB of num_in maps to MSB of num_out.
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
