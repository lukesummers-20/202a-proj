// ============================================================================
// 16-bit Carry-Lookahead Adder block
//   - Two-level lookahead: 4-bit groups with group generate/propagate (GG/GP)
//   - Group carries are produced by a second-level lookahead network
//   - Bit carries inside each group are produced directly from g/p terms
// ============================================================================
module cla_16bit (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire        cin,
    output wire [15:0] s,
    output wire        cout
);

    // Bit-level generate / propagate
    wire [15:0] g = a & b;
    wire [15:0] p = a ^ b;

    // Group-level generate / propagate for four 4-bit groups
    wire [3:0] GG;
    wire [3:0] GP;

    assign GP[0] = p[3]  & p[2]  & p[1]  & p[0];
    assign GP[1] = p[7]  & p[6]  & p[5]  & p[4];
    assign GP[2] = p[11] & p[10] & p[9]  & p[8];
    assign GP[3] = p[15] & p[14] & p[13] & p[12];

    assign GG[0] = g[3]  | (p[3]  & g[2])  | (p[3]  & p[2]  & g[1])  | (p[3]  & p[2]  & p[1]  & g[0]);
    assign GG[1] = g[7]  | (p[7]  & g[6])  | (p[7]  & p[6]  & g[5])  | (p[7]  & p[6]  & p[5]  & g[4]);
    assign GG[2] = g[11] | (p[11] & g[10]) | (p[11] & p[10] & g[9])  | (p[11] & p[10] & p[9]  & g[8]);
    assign GG[3] = g[15] | (p[15] & g[14]) | (p[15] & p[14] & g[13]) | (p[15] & p[14] & p[13] & g[12]);

    // Second-level carry lookahead: carry into each group
    wire [4:0] gc; // gc[k] = carry into group k, gc[4] = carry out of block
    assign gc[0] = cin;
    assign gc[1] = GG[0] | (GP[0] & cin);
    assign gc[2] = GG[1] | (GP[1] & GG[0]) | (GP[1] & GP[0] & cin);
    assign gc[3] = GG[2] | (GP[2] & GG[1]) | (GP[2] & GP[1] & GG[0])
                         | (GP[2] & GP[1] & GP[0] & cin);
    assign gc[4] = GG[3] | (GP[3] & GG[2]) | (GP[3] & GP[2] & GG[1])
                         | (GP[3] & GP[2] & GP[1] & GG[0])
                         | (GP[3] & GP[2] & GP[1] & GP[0] & cin);

    assign cout = gc[4];

    // Within-group carry lookahead: returns carries into bit 0..3 of the group
    // (bits [3:0] of the result) for a 4-bit group with carry-in cin.
    function [3:0] group_carries;
        input [3:0] gg;
        input [3:0] pp;
        input       ci;
        begin
            group_carries[0] = ci;
            group_carries[1] = gg[0] | (pp[0] & ci);
            group_carries[2] = gg[1] | (pp[1] & gg[0]) | (pp[1] & pp[0] & ci);
            group_carries[3] = gg[2] | (pp[2] & gg[1]) | (pp[2] & pp[1] & gg[0])
                                     | (pp[2] & pp[1] & pp[0] & ci);
        end
    endfunction

    wire [3:0] c0 = group_carries(g[3:0],   p[3:0],   gc[0]);
    wire [3:0] c1 = group_carries(g[7:4],   p[7:4],   gc[1]);
    wire [3:0] c2 = group_carries(g[11:8],  p[11:8],  gc[2]);
    wire [3:0] c3 = group_carries(g[15:12], p[15:12], gc[3]);

    // Sum generation
    assign s[3:0]   = p[3:0]   ^ c0;
    assign s[7:4]   = p[7:4]   ^ c1;
    assign s[11:8]  = p[11:8]  ^ c2;
    assign s[15:12] = p[15:12] ^ c3;

endmodule


// ============================================================================
// 32-bit adder built from two 16-bit CLA blocks (ripple of blocks through
// the block carry-out, each block internally carry-lookahead).
// ============================================================================
module adder_32bit (
    input  wire [32:1] A,
    input  wire [32:1] B,
    output wire [32:1] S,
    output wire        C32
);

    wire c16; // carry between the two 16-bit CLA blocks

    // Lower 16 bits: A[16:1], B[16:1], carry-in = 0
    cla_16bit u_cla_lo (
        .a    (A[16:1]),
        .b    (B[16:1]),
        .cin  (1'b0),
        .s    (S[16:1]),
        .cout (c16)
    );

    // Upper 16 bits: A[32:17], B[32:17], carry-in = carry from lower block
    cla_16bit u_cla_hi (
        .a    (A[32:17]),
        .b    (B[32:17]),
        .cin  (c16),
        .s    (S[32:17]),
        .cout (C32)
    );

endmodule
