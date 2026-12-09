// 4-bit carry-lookahead block
module cla4 (
    input  [4:1] a,
    input  [4:1] b,
    input        cin,
    output [4:1] s,
    output       cout,
    output       pg,   // group propagate
    output       gg    // group generate
);
    wire [4:1] p = a ^ b;
    wire [4:1] g = a & b;

    wire c1 = g[1] | (p[1] & cin);
    wire c2 = g[2] | (p[2] & g[1]) | (p[2] & p[1] & cin);
    wire c3 = g[3] | (p[3] & g[2]) | (p[3] & p[2] & g[1])
            | (p[3] & p[2] & p[1] & cin);
    wire c4 = g[4] | (p[4] & g[3]) | (p[4] & p[3] & g[2])
            | (p[4] & p[3] & p[2] & g[1])
            | (p[4] & p[3] & p[2] & p[1] & cin);

    assign s    = p ^ {c3, c2, c1, cin};
    assign cout = c4;
    assign pg   = p[4] & p[3] & p[2] & p[1];
    assign gg   = g[4] | (p[4] & g[3]) | (p[4] & p[3] & g[2])
                | (p[4] & p[3] & p[2] & g[1]);
endmodule

// 16-bit carry-lookahead block built from four 4-bit CLA blocks
module cla16 (
    input  [16:1] a,
    input  [16:1] b,
    input         cin,
    output [16:1] s,
    output        cout,
    output        pg,   // group propagate of 16-bit block
    output        gg    // group generate of 16-bit block
);
    wire [4:1] pgrp;
    wire [4:1] ggrp;
    wire [4:0] cblk;    // carry into each 4-bit block: cblk[0] = cin

    assign cblk[0] = cin;
    assign cblk[1] = ggrp[1] | (pgrp[1] & cblk[0]);
    assign cblk[2] = ggrp[2] | (pgrp[2] & ggrp[1]) | (pgrp[2] & pgrp[1] & cblk[0]);
    assign cblk[3] = ggrp[3] | (pgrp[3] & ggrp[2]) | (pgrp[3] & pgrp[2] & ggrp[1])
                   | (pgrp[3] & pgrp[2] & pgrp[1] & cblk[0]);
    assign cblk[4] = ggrp[4] | (pgrp[4] & ggrp[3]) | (pgrp[4] & pgrp[3] & ggrp[2])
                   | (pgrp[4] & pgrp[3] & pgrp[2] & ggrp[1])
                   | (pgrp[4] & pgrp[3] & pgrp[2] & pgrp[1] & cblk[0]);

    wire [4:1] unused_cout;

    cla4 u0 (.a(a[4:1]),   .b(b[4:1]),   .cin(cblk[0]), .s(s[4:1]),   .cout(unused_cout[1]), .pg(pgrp[1]), .gg(ggrp[1]));
    cla4 u1 (.a(a[8:5]),   .b(b[8:5]),   .cin(cblk[1]), .s(s[8:5]),   .cout(unused_cout[2]), .pg(pgrp[2]), .gg(ggrp[2]));
    cla4 u2 (.a(a[12:9]),  .b(b[12:9]),  .cin(cblk[2]), .s(s[12:9]),  .cout(unused_cout[3]), .pg(pgrp[3]), .gg(ggrp[3]));
    cla4 u3 (.a(a[16:13]), .b(b[16:13]), .cin(cblk[3]), .s(s[16:13]), .cout(unused_cout[4]), .pg(pgrp[4]), .gg(ggrp[4]));

    assign pg   = pgrp[4] & pgrp[3] & pgrp[2] & pgrp[1];
    assign gg   = ggrp[4] | (pgrp[4] & ggrp[3]) | (pgrp[4] & pgrp[3] & ggrp[2])
                | (pgrp[4] & pgrp[3] & pgrp[2] & ggrp[1]);
    assign cout = gg | (pg & cin);
endmodule

// 32-bit adder built from two 16-bit CLA blocks
module adder_32bit (
    input  [32:1] A,
    input  [32:1] B,
    output [32:1] S,
    output        C32
);
    wire g_lo, p_lo;
    wire c16;
    wire p_hi, g_hi;

    // Low 16 bits: carry-in is 0
    cla16 u_lo (
        .a   (A[16:1]),
        .b   (B[16:1]),
        .cin (1'b0),
        .s   (S[16:1]),
        .cout(c16),
        .pg  (p_lo),
        .gg  (g_lo)
    );

    // High 16 bits: carry-in is the carry out of the low block (c16 = G_lo)
    cla16 u_hi (
        .a   (A[32:17]),
        .b   (B[32:17]),
        .cin (c16),
        .s   (S[32:17]),
        .cout(C32),
        .pg  (p_hi),
        .gg  (g_hi)
    );
endmodule
