// ============================================================================
// Module:      signed_unsigned_comparator
// Description: Parameterized, purely combinational magnitude/signed comparator.
//
//   i_mode = 1 : Signed mode. Inputs are two's-complement signed integers.
//                The MSB is the sign bit, so the comparison follows signed
//                ordering (MIN < ... < -1 < 0 < 1 < ... < MAX).
//   i_mode = 0 : Magnitude mode. The sign bit (MSB) is ignored and the lower
//                WIDTH-1 bits are compared as unsigned magnitudes.
//
//   i_enable low forces all outputs low, regardless of mode or inputs.
//
// Implementation note:
//   Signed comparison is mapped onto an unsigned comparison by inverting the
//   MSB of both operands (offset-binary transform). Magnitude comparison is
//   mapped onto an unsigned comparison by masking the MSB to zero. Both paths
//   share a single unsigned relational comparator.
// ============================================================================

module signed_unsigned_comparator #(
    parameter int unsigned WIDTH = 5
) (
    input  logic [WIDTH-1:0] i_A,
    input  logic [WIDTH-1:0] i_B,
    input  logic             i_enable,
    input  logic             i_mode,
    output logic             o_greater,
    output logic             o_less,
    output logic             o_equal
);

    // -------------------------------------------------------------------------
    // Local constants
    // -------------------------------------------------------------------------
    // Mask selecting only the sign / MSB bit of an operand.
    localparam logic [WIDTH-1:0] SIGN_BIT_MASK = {1'b1, {(WIDTH-1){1'b0}}};

    // -------------------------------------------------------------------------
    // Operand conditioning
    //   Signed mode    : flip MSB -> unsigned compare yields signed ordering.
    //   Magnitude mode : clear MSB -> unsigned compare on magnitude bits only.
    // -------------------------------------------------------------------------
    logic [WIDTH-1:0] cmp_a;
    logic [WIDTH-1:0] cmp_b;

    assign cmp_a = i_mode ? (i_A ^ SIGN_BIT_MASK) : (i_A & ~SIGN_BIT_MASK);
    assign cmp_b = i_mode ? (i_B ^ SIGN_BIT_MASK) : (i_B & ~SIGN_BIT_MASK);

    // -------------------------------------------------------------------------
    // Unsigned relational comparison and enable gating
    // -------------------------------------------------------------------------
    logic cmp_gt;
    logic cmp_lt;
    logic cmp_eq;

    assign cmp_gt = (cmp_a >  cmp_b);
    assign cmp_lt = (cmp_a <  cmp_b);
    assign cmp_eq = (cmp_a == cmp_b);

    assign o_greater = i_enable & cmp_gt;
    assign o_less    = i_enable & cmp_lt;
    assign o_equal   = i_enable & cmp_eq;

endmodule
