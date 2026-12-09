// -----------------------------------------------------------------------------
// Module:      signed_unsigned_comparator
// Description: Parameterized, purely combinational magnitude/signed comparator.
//              - Signed mode    (i_mode = 1): inputs are two's complement signed
//                                integers. The MSB is the sign bit. Comparison is
//                                performed by biasing (inverting the MSB) both
//                                operands, which maps the two's complement range
//                                onto an unsigned ordering that preserves the
//                                signed relationship.
//              - Magnitude mode (i_mode = 0): inputs are compared as unsigned
//                                magnitudes across all WIDTH bits.
//              - When i_enable is low, all outputs are forced low.
// -----------------------------------------------------------------------------
module signed_unsigned_comparator #(
    parameter int WIDTH = 5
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
    // Operand preparation
    // In signed mode, flipping the MSB of each operand (offset-binary encoding)
    // converts two's complement ordering into unsigned ordering:
    //   most negative (100...0) -> 000...0
    //   zero            (000...0) -> 100...0
    //   most positive   (011...1) -> 111...1
    // In magnitude mode the mask is zero and operands pass through unchanged.
    // -------------------------------------------------------------------------
    localparam logic [WIDTH-1:0] SIGN_BIT_MASK = {1'b1, {(WIDTH-1){1'b0}}};

    logic [WIDTH-1:0] sign_flip_mask;
    logic [WIDTH-1:0] operand_a;
    logic [WIDTH-1:0] operand_b;

    assign sign_flip_mask = i_mode ? SIGN_BIT_MASK : '0;
    assign operand_a      = i_A ^ sign_flip_mask;
    assign operand_b      = i_B ^ sign_flip_mask;

    // -------------------------------------------------------------------------
    // Comparison and output gating
    // -------------------------------------------------------------------------
    logic cmp_greater;
    logic cmp_less;
    logic cmp_equal;

    assign cmp_greater = (operand_a > operand_b);
    assign cmp_less    = (operand_a < operand_b);
    assign cmp_equal   = (operand_a == operand_b);

    assign o_greater = i_enable & cmp_greater;
    assign o_less    = i_enable & cmp_less;
    assign o_equal   = i_enable & cmp_equal;

endmodule
