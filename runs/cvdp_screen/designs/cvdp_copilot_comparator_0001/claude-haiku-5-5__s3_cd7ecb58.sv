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

    // Mask selecting the MSB (sign bit)
    localparam logic [WIDTH-1:0] SIGN_BIT = WIDTH'(1) << (WIDTH - 1);

    // Normalized comparison keys:
    // Signed mode: flipping the sign bit maps two's complement ordering onto unsigned ordering.
    // Magnitude mode: the sign bit is forced to 0 so only the magnitude bits are compared.
    logic [WIDTH-1:0] a_key;
    logic [WIDTH-1:0] b_key;

    assign a_key = i_mode ? (i_A ^ SIGN_BIT) : (i_A & ~SIGN_BIT);
    assign b_key = i_mode ? (i_B ^ SIGN_BIT) : (i_B & ~SIGN_BIT);

    // Combinational comparison, gated by enable
    assign o_greater = i_enable & (a_key >  b_key);
    assign o_less    = i_enable & (a_key <  b_key);
    assign o_equal   = i_enable & (a_key == b_key);

endmodule
