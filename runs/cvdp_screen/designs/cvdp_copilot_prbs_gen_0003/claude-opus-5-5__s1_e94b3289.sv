// cvdp_prbs_gen.sv
// Parameterizable PRBS generator / checker.
//   CHECK_MODE = 0 : generator. data_out carries the PRBS pattern
//                    (data_in is expected to be tied to 0).
//   CHECK_MODE = 1 : checker. data_in is loaded into the PRBS register,
//                    and data_out = data_in XOR expected PRBS.
//                    Any non-zero bit in data_out flags an error.
// Polynomial: x^POLY_LENGTH + x^POLY_TAP + 1 (default PRBS31: x^31 + x^3 + 1)

module cvdp_prbs_gen #(
  parameter int CHECK_MODE  = 0,
  parameter int POLY_LENGTH = 31,
  parameter int POLY_TAP    = 3,
  parameter int WIDTH       = 16
)(
  input  logic             clk,
  input  logic             rst,
  input  logic [WIDTH-1:0] data_in,
  output logic [WIDTH-1:0] data_out
);

  // PRBS state register. Bits are indexed 1..POLY_LENGTH so that
  // tap positions map directly onto register indices.
  logic [1:POLY_LENGTH] prbs_reg;

  // Per-stage PRBS states, unrolled once for each output bit.
  logic [1:POLY_LENGTH] prbs [0:WIDTH];

  // Feedback bit for each stage.
  logic [WIDTH-1:0] prbs_xor_a;

  // Output bit for each stage (generator output or checker error bit).
  logic [WIDTH-1:0] prbs_xor_b;

  // Bit inserted at the MSB of the next stage.
  logic [WIDTH-1:0] prbs_msb;

  assign prbs[0] = prbs_reg;

  genvar i;
  generate
    for (i = 0; i < WIDTH; i++) begin : g_stage
      // Feedback: XOR of the tap bit and the last bit.
      assign prbs_xor_a[i] = prbs[i][POLY_TAP] ^ prbs[i][POLY_LENGTH];

      // Generator: data_in is 0, so this is the PRBS bit.
      // Checker: this is the error bit.
      assign prbs_xor_b[i] = prbs_xor_a[i] ^ data_in[i];

      // Generator mode feeds back the computed bit.
      // Checker mode loads the incoming data bit.
      assign prbs_msb[i]   = (CHECK_MODE == 0) ? prbs_xor_a[i] : data_in[i];

      // Shift right and insert the new bit at the MSB (index 1).
      if (POLY_LENGTH > 1) begin : g_shift
        assign prbs[i+1] = {prbs_msb[i], prbs[i][1:POLY_LENGTH-1]};
      end else begin : g_noshift
        assign prbs[i+1] = prbs_msb[i];
      end
    end
  endgenerate

  // Sequential update with synchronous active-high reset.
  always_ff @(posedge clk) begin
    if (rst) begin
      prbs_reg <= {POLY_LENGTH{1'b1}};
      data_out <= {WIDTH{1'b1}};
    end else begin
      prbs_reg <= prbs[WIDTH];
      data_out <= prbs_xor_b;
    end
  end

endmodule
