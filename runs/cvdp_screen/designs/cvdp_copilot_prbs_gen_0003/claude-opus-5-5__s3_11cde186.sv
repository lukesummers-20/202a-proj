//------------------------------------------------------------------------------
// cvdp_prbs_gen
//------------------------------------------------------------------------------
// Configurable PRBS generator / checker.
//
//  CHECK_MODE = 0 : Generator mode. data_in is expected to be tied to 0.
//                   data_out carries WIDTH bits of the PRBS sequence per clock.
//  CHECK_MODE = 1 : Checker mode. Incoming data_in is loaded into the PRBS
//                   register chain (self-synchronizing). data_out is the XOR
//                   of data_in with the locally predicted PRBS bits; any
//                   non-zero value indicates an error.
//
//  Polynomial : x^POLY_LENGTH + x^POLY_TAP + 1
//  Seed       : all ones on (synchronous, active-high) reset.
//------------------------------------------------------------------------------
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

  // PRBS state register, indexed 1..POLY_LENGTH to match polynomial notation
  logic [1:POLY_LENGTH] prbs_reg;

  // Intermediate PRBS states for each bit processed within one clock cycle
  logic [1:POLY_LENGTH] prbs [0:WIDTH];

  logic [WIDTH-1:0] prbs_xor_a;  // generated PRBS bit
  logic [WIDTH-1:0] prbs_xor_b;  // generated bit XOR data_in
  logic [WIDTH-1:0] prbs_msb;    // bit inserted at MSB of next stage

  logic [WIDTH-1:0] data_out_reg;

  assign prbs[0] = prbs_reg;

  genvar i;
  generate
    for (i = 0; i < WIDTH; i = i + 1) begin : g_prbs_bits
      // Feedback: XOR of tap position and polynomial length position
      assign prbs_xor_a[i] = prbs[i][POLY_TAP] ^ prbs[i][POLY_LENGTH];
      // Compare / combine with incoming data
      assign prbs_xor_b[i] = prbs_xor_a[i] ^ data_in[i];
      // Generator: feed back generated bit; Checker: load incoming data bit
      assign prbs_msb[i]   = (CHECK_MODE == 0) ? prbs_xor_a[i] : data_in[i];
      // Shift right, inserting new bit at MSB (position 1)
      if (POLY_LENGTH > 1) begin : g_shift
        assign prbs[i+1] = {prbs_msb[i], prbs[i][1:POLY_LENGTH-1]};
      end else begin : g_single
        assign prbs[i+1] = prbs_msb[i];
      end
    end
  endgenerate

  always_ff @(posedge clk) begin
    if (rst) begin
      prbs_reg     <= {POLY_LENGTH{1'b1}};
      data_out_reg <= {WIDTH{1'b1}};
    end else begin
      prbs_reg     <= prbs[WIDTH];
      data_out_reg <= prbs_xor_b;
    end
  end

  assign data_out = data_out_reg;

endmodule
