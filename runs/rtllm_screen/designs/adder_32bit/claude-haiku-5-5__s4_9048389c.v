// 16-bit Carry-Lookahead Adder block
// Carries are computed directly from generate/propagate terms (flat lookahead),
// not by rippling through the bit slices.
module cla_16bit (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire        cin,
    output wire [15:0] s,
    output wire        cout
);

    wire [15:0] g = a & b;   // generate
    wire [15:0] p = a ^ b;   // propagate

    // Carry out of bit k (i.e., carry into bit k+1), expressed as a
    // sum-of-products of g, p and cin:
    //   c_{k+1} = OR_{j=0..k} ( g[j] & AND_{m=j+1..k} p[m] ) | ( cin & AND_{m=0..k} p[m] )
    function automatic carry_out_k;
        input [15:0] gi;
        input [15:0] pi;
        input        ci;
        input integer k;
        integer j, m;
        reg   res, t;
        begin
            res = 1'b0;
            for (j = 0; j <= k; j = j + 1) begin
                t = gi[j];
                for (m = j + 1; m <= k; m = m + 1)
                    t = t & pi[m];
                res = res | t;
            end
            t = ci;
            for (m = 0; m <= k; m = m + 1)
                t = t & pi[m];
            res = res | t;
            carry_out_k = res;
        end
    endfunction

    // Carry vector: c[0] = cin, c[k+1] = carry out of bit k
    wire [16:0] c;
    assign c[0] = cin;

    genvar k;
    generate
        for (k = 0; k < 16; k = k + 1) begin : CARRY_GEN
            assign c[k+1] = carry_out_k(g, p, cin, k);
        end
    endgenerate

    // Sum bits
    assign s    = p ^ c[15:0];
    assign cout = c[16];

endmodule


// 32-bit adder built from two 16-bit CLA blocks (ripple between blocks)
module adder_32bit (
    input  wire [32:1] A,
    input  wire [32:1] B,
    output wire [32:1] S,
    output wire        C32
);

    wire c16;  // carry from lower 16-bit block into upper block

    // Lower 16 bits: A[16:1] + B[16:1], carry-in = 0
    cla_16bit u_cla_lo (
        .a    (A[16:1]),
        .b    (B[16:1]),
        .cin  (1'b0),
        .s    (S[16:1]),
        .cout (c16)
    );

    // Upper 16 bits: A[32:17] + B[32:17], carry-in = c16
    cla_16bit u_cla_hi (
        .a    (A[32:17]),
        .b    (B[32:17]),
        .cin  (c16),
        .s    (S[32:17]),
        .cout (C32)
    );

endmodule
