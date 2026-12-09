//==============================================================================
// Module: cvdp_prbs_gen
// Description: Configurable PRBS (LFSR-based) generator and checker.
//
//   CHECK_MODE = 0 : Generator. data_out carries WIDTH bits of the PRBS
//                    sequence produced by the LFSR. data_in is expected to be 0.
//   CHECK_MODE = 1 : Checker. The locally generated PRBS bits are XORed with
//                    data_in. data_out is the error word; any non-zero bit
//                    indicates a mismatch.
//
// LFSR structure (1-based tap positions, as in the specification):
//   feedback = prbs[POLY_LENGTH] ^ prbs[POLY_TAP]
//   The register shifts right and the feedback bit is inserted at the MSB.
//   For x^31 + x^3 + 1: POLY_LENGTH = 31, POLY_TAP = 3.
//
// Each clock cycle the LFSR advances WIDTH times, producing WIDTH output bits
// (bit i of the output word is the i-th generated bit of that cycle).
//
// Reset: the PRBS register is loaded with all ones and data_out with all ones.
// Latency: outputs are registered, so data_out reflects data_in one clock later.
//==============================================================================

module cvdp_prbs_gen #(
    parameter int CHECK_MODE = 0,   // 0: generator, 1: checker
    parameter int POLY_LENGTH = 31, // LFSR length (number of stages)
    parameter int POLY_TAP    = 3,  // Tap position XORed with POLY_LENGTH
    parameter int WIDTH       = 16  // Width of data_in / data_out
)(
    input  logic             clk,      // Rising-edge clock
    input  logic             rst,      // Synchronous active-high reset
    input  logic [WIDTH-1:0] data_in,  // Checker input (tied to 0 in generator mode)
    output logic [WIDTH-1:0] data_out  // Generated PRBS or error word
);

    //--------------------------------------------------------------------------
    // Internal signals
    //--------------------------------------------------------------------------
    logic [POLY_LENGTH-1:0] prbs_q;     // Current LFSR state
    logic [POLY_LENGTH-1:0] prbs_d;     // Next LFSR state
    logic [WIDTH-1:0]       gen_word;   // WIDTH generated PRBS bits for this cycle
    logic [WIDTH-1:0]       out_d;      // Next value of data_out
    logic [POLY_LENGTH-1:0] tmp;        // Scratch state used in the bit loop
    logic                   fb;         // Feedback bit of the current iteration

    //--------------------------------------------------------------------------
    // Combinational LFSR advance: produce WIDTH bits and the next state
    //--------------------------------------------------------------------------
    always_comb begin
        tmp      = prbs_q;
        gen_word = '0;
        fb       = 1'b0;
        for (int i = 0; i < WIDTH; i++) begin
            // 1-based tap positions mapped to 0-based indices
            fb = tmp[POLY_LENGTH-1] ^ tmp[POLY_TAP-1];
            // Shift right, insert feedback at MSB
            tmp = {fb, tmp[POLY_LENGTH-1:1]};
            gen_word[i] = fb;
        end
        prbs_d = tmp;
    end

    //--------------------------------------------------------------------------
    // Output word selection
    //   Generator: PRBS pattern
    //   Checker  : XOR of incoming data with the expected PRBS (error bits)
    //--------------------------------------------------------------------------
    always_comb begin
        if (CHECK_MODE == 0) begin
            out_d = gen_word;
        end else begin
            out_d = data_in ^ gen_word;
        end
    end

    //--------------------------------------------------------------------------
    // Sequential logic: synchronous reset to all ones, registered outputs
    //--------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_q   <= {POLY_LENGTH{1'b1}};
            data_out <= {WIDTH{1'b1}};
        end else begin
            prbs_q   <= prbs_d;
            data_out <= out_d;
        end
    end

endmodule
