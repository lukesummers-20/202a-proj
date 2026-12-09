// cvdp_prbs_gen
// Configurable PRBS generator / checker based on an LFSR.
//
// Polynomial: x^POLY_LENGTH + x^POLY_TAP + 1
//
// Generator mode (CHECK_MODE = 0):
//   - The LFSR runs freely and data_out carries the generated PRBS pattern.
//   - data_in is expected to be tied to all zeros.
//
// Checker mode (CHECK_MODE = 1):
//   - Incoming data is loaded into the PRBS register (self-synchronizing).
//   - data_out = data_in XOR expected PRBS. Any non-zero bit is an error.
//
// Reset (synchronous, active high):
//   - PRBS register is set to all ones.
//   - data_out is set to all ones.
//
// There is a one clock-cycle latency from input to output.

module cvdp_prbs_gen #(
    parameter int CHECK_MODE  = 0,   // 0: generator, 1: checker
    parameter int POLY_LENGTH = 31,  // LFSR length
    parameter int POLY_TAP    = 3,   // feedback tap position
    parameter int WIDTH       = 16   // data bus width
) (
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] data_in,
    output logic [WIDTH-1:0] data_out
);

    // PRBS state register. Bit 1 is the MSB and bit POLY_LENGTH is the LSB.
    // This indexing matches the polynomial tap positions directly.
    logic [1:POLY_LENGTH] prbs_reg;

    // Intermediate PRBS states, one per processed data bit.
    logic [1:POLY_LENGTH] prbs [0:WIDTH];

    logic [WIDTH-1:0] prbs_xor_a;  // generated PRBS bit
    logic [WIDTH-1:0] prbs_xor_b;  // generated bit XOR input bit
    logic [WIDTH-1:0] prbs_msb;    // bit shifted into MSB

    assign prbs[0] = prbs_reg;

    genvar i;
    generate
        for (i = 0; i < WIDTH; i++) begin : g_prbs
            // Feedback: XOR of the tap bit and the last bit.
            assign prbs_xor_a[i] = prbs[i][POLY_TAP] ^ prbs[i][POLY_LENGTH];

            // Output and compare: XOR with the input data.
            assign prbs_xor_b[i] = prbs_xor_a[i] ^ data_in[i];

            // MSB insertion. Use generated feedback in generator mode,
            // or the incoming data in checker mode.
            if (CHECK_MODE == 0) begin : g_gen
                assign prbs_msb[i] = prbs_xor_a[i];
            end else begin : g_chk
                assign prbs_msb[i] = data_in[i];
            end

            // Shift right and insert the new bit at the MSB.
            if (POLY_LENGTH > 1) begin : g_shift
                assign prbs[i+1] = {prbs_msb[i], prbs[i][1:POLY_LENGTH-1]};
            end else begin : g_noshift
                assign prbs[i+1] = prbs_msb[i];
            end
        end
    endgenerate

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
