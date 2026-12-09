// -----------------------------------------------------------------------------
// cvdp_prbs_gen
//   Parameterizable PRBS generator / checker.
//
//   CHECK_MODE = 0 : Generator. data_out carries the generated PRBS pattern
//                    (data_in is expected to be tied to all zeros).
//   CHECK_MODE = 1 : Checker. Incoming data is loaded into the PRBS registers
//                    and compared against the locally generated pattern.
//                    Any non-zero bit in data_out indicates an error.
//
//   Polynomial : x^POLY_LENGTH + x^POLY_TAP + 1
//   Seed       : all ones on (synchronous, active-high) reset.
// -----------------------------------------------------------------------------
module cvdp_prbs_gen #(
    parameter int CHECK_MODE  = 0,
    parameter int POLY_LENGTH = 31,
    parameter int POLY_TAP    = 3,
    parameter int WIDTH       = 16
) (
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] data_in,
    output logic [WIDTH-1:0] data_out
);

    // PRBS state register, indexed 1..POLY_LENGTH (bit 1 is MSB)
    logic [1:POLY_LENGTH] prbs_reg;

    // Intermediate PRBS states for each bit processed in a cycle
    logic [1:POLY_LENGTH] prbs [0:WIDTH];

    logic [WIDTH-1:0] prbs_xor_a;  // feedback bit (generated PRBS bit)
    logic [WIDTH-1:0] prbs_xor_b;  // output bit (generated ^ data_in)
    logic [WIDTH-1:0] prbs_msb;    // bit shifted into MSB

    always_comb begin
        prbs[0] = prbs_reg;
        for (int i = 0; i < WIDTH; i++) begin
            prbs_xor_a[i] = prbs[i][POLY_TAP] ^ prbs[i][POLY_LENGTH];
            prbs_xor_b[i] = prbs_xor_a[i] ^ data_in[i];
            prbs_msb[i]   = (CHECK_MODE == 0) ? prbs_xor_a[i] : data_in[i];
            if (POLY_LENGTH > 1)
                prbs[i+1] = {prbs_msb[i], prbs[i][1:POLY_LENGTH-1]};
            else
                prbs[i+1] = prbs_msb[i];
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_reg <= '1;
            data_out <= '1;
        end else begin
            prbs_reg <= prbs[WIDTH];
            data_out <= prbs_xor_b;
        end
    end

endmodule
