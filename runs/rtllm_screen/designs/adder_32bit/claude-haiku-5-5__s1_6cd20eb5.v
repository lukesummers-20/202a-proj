// 16-bit carry-lookahead adder block.
// Built from four 4-bit lookahead groups. Each group produces a group
// generate (GG) and group propagate (PG) so that wider adders can be
// constructed hierarchically.
module cla_16bit (
    input  [16:1] A,
    input  [16:1] B,
    input         Cin,
    output [16:1] S,
    output        Cout,
    output        GG,   // group generate for the whole 16-bit block
    output        PG    // group propagate for the whole 16-bit block
);

    wire [16:1] g = A & B;   // bit generate
    wire [16:1] p = A ^ B;   // bit propagate

    // Carry-lookahead for a 4-bit group.
    // Returns carries out of bit0..bit3 of the group: {c4, c3, c2, c1}
    // where c1 is carry out of bit0, ..., c4 is carry out of bit3.
    function [3:0] cla4;
        input [3:0] gi;
        input [3:0] pi;
        input       ci;
        begin
            cla4[0] = gi[0] | (pi[0] & ci);
            cla4[1] = gi[1] | (pi[1] & gi[0]) | (pi[1] & pi[0] & ci);
            cla4[2] = gi[2] | (pi[2] & gi[1]) | (pi[2] & pi[1] & gi[0])
                    | (pi[2] & pi[1] & pi[0] & ci);
            cla4[3] = gi[3] | (pi[3] & gi[2]) | (pi[3] & pi[2] & gi[1])
                    | (pi[3] & pi[2] & pi[1] & gi[0])
                    | (pi[3] & pi[2] & pi[1] & pi[0] & ci);
        end
    endfunction

    // Group generate for a 4-bit group (no carry-in)
    function gg4;
        input [3:0] gi;
        input [3:0] pi;
        begin
            gg4 = gi[3] | (pi[3] & gi[2]) | (pi[3] & pi[2] & gi[1])
                | (pi[3] & pi[2] & pi[1] & gi[0]);
        end
    endfunction

    // Group propagate for a 4-bit group
    function pg4;
        input [3:0] pi;
        begin
            pg4 = &pi;
        end
    endfunction

    // Group generate / propagate signals
    wire G0 = gg4(g[4:1],   p[4:1]);
    wire G1 = gg4(g[8:5],   p[8:5]);
    wire G2 = gg4(g[12:9],  p[12:9]);
    wire G3 = gg4(g[16:13], p[16:13]);

    wire P0 = pg4(p[4:1]);
    wire P1 = pg4(p[8:5]);
    wire P2 = pg4(p[12:9]);
    wire P3 = pg4(p[16:13]);

    // Group carry-in lookahead
    wire cg1 = G0 | (P0 & Cin);
    wire cg2 = G1 | (P1 & G0) | (P1 & P0 & Cin);
    wire cg3 = G2 | (P2 & G1) | (P2 & P1 & G0) | (P2 & P1 & P0 & Cin);
    wire cg4 = G3 | (P3 & G2) | (P3 & P2 & G1) | (P3 & P2 & P1 & G0)
             | (P3 & P2 & P1 & P0 & Cin);

    // Intra-group carries
    wire [3:0] c_g0 = cla4(g[4:1],   p[4:1],   Cin);
    wire [3:0] c_g1 = cla4(g[8:5],   p[8:5],   cg1);
    wire [3:0] c_g2 = cla4(g[12:9],  p[12:9],  cg2);
    wire [3:0] c_g3 = cla4(g[16:13], p[16:13], cg3);

    // Sum bits: sum_i = p_i ^ carry_into_i
    assign S[4:1]   = p[4:1]   ^ {c_g0[2:0], Cin};
    assign S[8:5]   = p[8:5]   ^ {c_g1[2:0], cg1};
    assign S[12:9]  = p[12:9]  ^ {c_g2[2:0], cg2};
    assign S[16:13] = p[16:13] ^ {c_g3[2:0], cg3};

    assign Cout = cg4;
    assign GG   = G0 & 1'b1 ? (G3 | (P3 & G2) | (P3 & P2 & G1) | (P3 & P2 & P1 & G0)) : 1'b0;
    assign PG   = P0 & P1 & P2 & P3;

endmodule


// 32-bit carry-lookahead adder built from two 16-bit CLA blocks.
// The low block takes Cin = 0; the high block's carry-in is produced
// by a lookahead on the low block's group generate. Carry-out C32 is
// computed from the group generate/propagate of both blocks.
module adder_32bit (
    input  [32:1] A,
    input  [32:1] B,
    output [32:1] S,
    output        C32
);

    wire G_lo, P_lo;
    wire G_hi, P_hi;
    wire c16;
    wire cout_lo_unused;
    wire cout_hi_unused;

    // Low 16 bits: carry-in is 0
    cla_16bit u_cla_lo (
        .A    (A[16:1]),
        .B    (B[16:1]),
        .Cin  (1'b0),
        .S    (S[16:1]),
        .Cout (cout_lo_unused),
        .GG   (G_lo),
        .PG   (P_lo)
    );

    // Carry into bit 17 from lookahead over the low block
    assign c16 = G_lo;   // since Cin of low block is 0

    // High 16 bits: carry-in from lookahead
    cla_16bit u_cla_hi (
        .A    (A[32:17]),
        .B    (B[32:17]),
        .Cin  (c16),
        .S    (S[32:17]),
        .Cout (cout_hi_unused),
        .GG   (G_hi),
        .PG   (P_hi)
    );

    // Final carry-out via group lookahead
    assign C32 = G_hi | (P_hi & c16);

endmodule
