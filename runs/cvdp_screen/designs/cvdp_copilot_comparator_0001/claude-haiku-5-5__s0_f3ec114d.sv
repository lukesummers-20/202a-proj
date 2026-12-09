// -----------------------------------------------------------------------------
// Module: signed_unsigned_comparator
// Description: Fully parameterized, purely combinational magnitude/signed
//              comparator with an enable input.
//
//   i_mode = 1 : Signed mode. Inputs are two's complement integers. The sign
//                bit (MSB) is inverted (biased) before an unsigned comparison,
//                which maps the signed ordering onto the unsigned ordering.
//   i_mode = 0 : Magnitude mode. Inputs are compared as unsigned magnitudes.
//
//   i_enable = 0 : All outputs are forced low regardless of inputs or mode.
// -----------------------------------------------------------------------------
module signed_unsigned_comparator #(
    parameter int WIDTH = 5  // Bit-width of i_A and i_B
) (
    input  logic [WIDTH-1:0] i_A,       // Operand A
    input  logic [WIDTH-1:0] i_B,       // Operand B
    input  logic             i_enable,  // Comparison enable (active high)
    input  logic             i_mode,    // 1: signed mode, 0: magnitude mode
    output logic             o_greater, // i_A > i_B (active high)
    output logic             o_less,    // i_A < i_B (active high)
    output logic             o_equal    // i_A == i_B (active high)
);

    // -------------------------------------------------------------------------
    // Local constants and signals
    // -------------------------------------------------------------------------

    // Mask selecting only the MSB (sign bit) of the operands
    localparam logic [WIDTH-1:0] SIGN_BIT = WIDTH'(1) << (WIDTH - 1);

    // Sign-bias mask: applied only in signed mode
    logic [WIDTH-1:0] bias_mask;

    // Biased operands used for unsigned comparison
    logic [WIDTH-1:0] a_biased;
    logic [WIDTH-1:0] b_biased;

    // -------------------------------------------------------------------------
    // Mode handling
    // In signed mode, inverting the MSB of both operands converts two's
    // complement ordering into unsigned ordering (offset-binary encoding).
    // In magnitude mode, the mask is zero and operands pass through unchanged.
    // -------------------------------------------------------------------------
    assign bias_mask = i_mode ? SIGN_BIT : '0;
    assign a_biased  = i_A ^ bias_mask;
    assign b_biased  = i_B ^ bias_mask;

    // -------------------------------------------------------------------------
    // Comparison with enable gating
    // -------------------------------------------------------------------------
    assign o_greater = i_enable & (a_biased > b_biased);
    assign o_less    = i_enable & (a_biased < b_biased);
    assign o_equal   = i_enable & (a_biased == b_biased);

endmodule
