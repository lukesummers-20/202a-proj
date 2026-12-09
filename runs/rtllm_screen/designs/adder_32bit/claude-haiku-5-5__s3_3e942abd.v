// 16-bit carry-lookahead adder block
// Carry into each bit is computed as a flat sum-of-products of generate/propagate
// terms, so no carry ripples through the block. Also outputs group generate (gg)
// and group propagate (gp) for use by a higher-level lookahead unit.
module cla16 (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire        cin,
    output wire [15:0] s,
    output wire        cout,
    output wire        gg,
    output wire        gp
);

    wire [15:0] g = a & b;   // bit generate
    wire [15:0] p = a ^ b;   // bit propagate

    reg  [16:0] cv;          // cv[i] = carry into bit i, cv[16] = carry out
    reg         G;           // group generate over all 16 bits
    reg         cc;
    reg         pr;
    integer     i, j;

    always @(*) begin
        // Carry lookahead: c[i+1] = g[i] + p[i]g[i-1] + ... + p[i]...p[0]cin
        cv[0] = cin;
        for (i = 0; i < 16; i = i + 1) begin
            cc = g[i];
            pr = p[i];
            for (j = i - 1; j >= 0; j = j - 1) begin
                cc = cc | (pr & g[j]);
                pr = pr & p[j];
            end
            cc = cc | (pr & cin);
            cv[i+1] = cc;
        end

        // Group generate (independent of cin)
        G = g[0];
        for (i = 1; i < 16; i = i + 1) begin
            G = g[i] | (p[i] & G);
        end
    end

    assign s    = p ^ cv[15:0];
    assign cout = cv[16];
    assign gg   = G;
    assign gp   = &p;

endmodule


// 32-bit carry-lookahead adder built from two 16-bit CLA blocks.
// A[1] / B[1] are the least significant bits.
module adder_32bit (
    input  wire [32:1] A,
    input  wire [32:1] B,
    output wire [32:1] S,
    output wire        C32
);

    wire c16;        // carry out of lower 16-bit block (carry into bit 17)
    wire g_lo, p_lo; // group generate / propagate of lower block
    wire g_hi, p_hi; // group generate / propagate of upper block
    wire cout_hi_unused;

    // Lower 16-bit block (bits 16..1), carry-in = 0
    cla16 u_cla_lo (
        .a    (A[16:1]),
        .b    (B[16:1]),
        .cin  (1'b0),
        .s    (S[16:1]),
        .cout (c16),
        .gg   (g_lo),
        .gp   (p_lo)
    );

    // Upper 16-bit block (bits 32..17), carry-in = carry out of lower block
    // (since lower block carry-in is 0, its carry out equals g_lo)
    cla16 u_cla_hi (
        .a    (A[32:17]),
        .b    (B[32:17]),
        .cin  (g_lo),
        .s    (S[32:17]),
        .cout (cout_hi_unused),
        .gg   (g_hi),
        .gp   (p_hi)
    );

    // Second-level lookahead for the final carry-out
    assign C32 = g_hi | (p_hi & g_lo);

endmodule
