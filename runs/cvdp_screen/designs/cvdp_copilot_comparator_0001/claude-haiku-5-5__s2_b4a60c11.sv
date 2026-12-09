// ============================================================================
// Module:      signed_unsigned_comparator
// File:        rtl/signed_comparator.sv
// Description: Parameterized, purely combinational magnitude/signed comparator.
//              - Signed mode   (i_mode = 1): two's complement comparison.
//                The MSB is treated as the sign bit.
//              - Magnitude mode (i_mode = 0): the sign bit (MSB) is ignored and
//                the lower WIDTH-1 bits are compared as unsigned magnitudes.
//              - i_enable gates all outputs; when low, all outputs are 0.
//
// Implementation: Each operand is mapped to a WIDTH-bit "comparison key" such
//                 that an unsigned compare of the keys yields the correct
//                 result for the selected mode.
//                 - Signed mode: the MSB is inverted (offset-binary bias), which
//                   maps two's complement ordering onto unsigned ordering.
//                   e.g. WIDTH=5: -16 (10000) -> 00000, 0 (00000) -> 10000,
//                   +15 (01111) -> 11111.
//                 - Magnitude mode: the MSB is forced to 0 and the remaining
//                   bits are passed through unchanged.
// ============================================================================

module signed_unsigned_comparator #(
    parameter int WIDTH = 5  // Bit-width of i_A and i_B (must be >= 2)
) (
    input  logic [WIDTH-1:0] i_A,       // Operand A
    input  logic [WIDTH-1:0] i_B,       // Operand B
    input  logic             i_enable,  // Comparison enable (active high)
    input  logic             i_mode,    // 1: signed mode, 0: magnitude mode
    output logic             o_greater, // i_A > i_B (when enabled)
    output logic             o_less,    // i_A < i_B (when enabled)
    output logic             o_equal    // i_A == i_B (when enabled)
);

    // -------------------------------------------------------------------------
    // Elaboration-time parameter check
    // -------------------------------------------------------------------------
    generate
        if (WIDTH < 2) begin : g_width_check
            $error("signed_unsigned_comparator: WIDTH must be >= 2 (got %0d)", WIDTH);
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Mode-dependent comparison keys
    // -------------------------------------------------------------------------
    logic [WIDTH-1:0] key_a;
    logic [WIDTH-1:0] key_b;

    // Signed mode: invert MSB (offset binary) so unsigned ordering matches
    //              two's complement ordering.
    // Magnitude mode: sign bit ignored (forced to 0); lower bits compared as-is.
    assign key_a = i_mode ? {~i_A[WIDTH-1], i_A[WIDTH-2:0]}
                          : {1'b0,          i_A[WIDTH-2:0]};

    assign key_b = i_mode ? {~i_B[WIDTH-1], i_B[WIDTH-2:0]}
                          : {1'b0,          i_B[WIDTH-2:0]};

    // -------------------------------------------------------------------------
    // Raw comparison results (unsigned compare of keys)
    // -------------------------------------------------------------------------
    logic cmp_greater;
    logic cmp_less;
    logic cmp_equal;

    assign cmp_greater = (key_a >  key_b);
    assign cmp_less    = (key_a <  key_b);
    assign cmp_equal   = (key_a == key_b);

    // -------------------------------------------------------------------------
    // Enable gating: all outputs forced low when i_enable is deasserted
    // -------------------------------------------------------------------------
    assign o_greater = i_enable & cmp_greater;
    assign o_less    = i_enable & cmp_less;
    assign o_equal   = i_enable & cmp_equal;

endmodule
