module adder_32bit (
    input  [32:1] A,
    input  [32:1] B,
    output [32:1] S,
    output        C32
);
    wire c16;

    cla_16bit u_cla_lo (
        .A   (A[16:1]),
        .B   (B[16:1]),
        .c0  (1'b0),
        .S   (S[16:1]),
        .px  (),
        .gx  (),
        .cout(c16)
    );

    cla_16bit u_cla_hi (
        .A   (A[32:17]),
        .B   (B[32:17]),
        .c0  (c16),
        .S   (S[32:17]),
        .px  (),
        .gx  (),
        .cout(C32)
    );
endmodule

// 16-bit CLA built from four 4-bit CLA blocks with a second-level lookahead unit
module cla_16bit (
    input  [16:1] A,
    input  [16:1] B,
    input         c0,
    output [16:1] S,
    output        px,
    output        gx,
    output        cout
);
    wire [3:0] p4, g4;
    wire c4, c8, c12;

    cla_4bit u0 (.A(A[4:1]),   .B(B[4:1]),   .c0(c0),  .S(S[4:1]),   .px(p4[0]), .gx(g4[0]));
    cla_4bit u1 (.A(A[8:5]),   .B(B[8:5]),   .c0(c4),  .S(S[8:5]),   .px(p4[1]), .gx(g4[1]));
    cla_4bit u2 (.A(A[12:9]),  .B(B[12:9]),  .c0(c8),  .S(S[12:9]),  .px(p4[2]), .gx(g4[2]));
    cla_4bit u3 (.A(A[16:13]), .B(B[16:13]), .c0(c12), .S(S[16:13]), .px(p4[3]), .gx(g4[3]));

    cla_logic u_lcu (
        .p (p4),
        .g (g4),
        .c0(c0),
        .c1(c4),
        .c2(c8),
        .c3(c12),
        .c4(cout),
        .px(px),
        .gx(gx)
    );
endmodule

// 4-bit CLA block
module cla_4bit (
    input  [4:1] A,
    input  [4:1] B,
    input        c0,
    output [4:1] S,
    output       px,
    output       gx
);
    wire [3:0] p = A ^ B;
    wire [3:0] g = A & B;
    wire c1, c2, c3, c4;

    cla_logic u_lcu (
        .p (p),
        .g (g),
        .c0(c0),
        .c1(c1),
        .c2(c2),
        .c3(c3),
        .c4(c4),
        .px(px),
        .gx(gx)
    );

    assign S = p ^ {c3, c2, c1, c0};
endmodule

// 4-bit lookahead carry unit
module cla_logic (
    input  [3:0] p,
    input  [3:0] g,
    input        c0,
    output       c1,
    output       c2,
    output       c3,
    output       c4,
    output       px,
    output       gx
);
    assign c1 = g[0] | (p[0] & c0);
    assign c2 = g[1] | (p[1] & g[0]) | (p[1] & p[0] & c0);
    assign c3 = g[2] | (p[2] & g[1]) | (p[2] & p[1] & g[0]) | (p[2] & p[1] & p[0] & c0);
    assign gx = g[3] | (p[3] & g[2]) | (p[3] & p[2] & g[1]) | (p[3] & p[2] & p[1] & g[0]);
    assign px = p[3] & p[2] & p[1] & p[0];
    assign c4 = gx | (px & c0);
endmodule
