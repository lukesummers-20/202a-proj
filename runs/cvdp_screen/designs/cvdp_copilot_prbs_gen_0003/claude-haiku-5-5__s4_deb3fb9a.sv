// ============================================================================
// Module: cvdp_prbs_gen
// Description: Configurable PRBS generator / checker based on an LFSR.
//
//   CHECK_MODE = 0 : Generator. data_out carries the generated PRBS word.
//   CHECK_MODE = 1 : Checker.   data_out = data_in XOR expected PRBS word.
//                               Any non-zero bit indicates a mismatch.
//
// LFSR:
//   - POLY_LENGTH-bit shift register, reset to all ones.
//   - Feedback bit = lfsr[POLY_LENGTH-1] XOR lfsr[POLY_TAP-1]
//     (1-indexed positions POLY_LENGTH and POLY_TAP).
//   - Each step shifts right and inserts the feedback bit at the MSB.
//   - WIDTH steps are performed per clock; the feedback bit produced at
//     step i forms bit i of the output word.
//
// Timing:
//   - All state is updated on the rising edge of clk.
//   - Synchronous, active-high reset: PRBS register and data_out are set
//     to all ones.
//   - One-clock-cycle latency from input to output (registered output).
// ============================================================================

module cvdp_prbs_gen #(
    parameter int CHECK_MODE  = 0,   // 0: generator, 1: checker
    parameter int POLY_LENGTH = 31,  // Number of LFSR stages
    parameter int POLY_TAP    = 3,   // Tap position XORed with POLY_LENGTH
    parameter int WIDTH       = 16   // Width of data_in / data_out
)(
    input  logic             clk,      // Rising-edge clock
    input  logic             rst,      // Synchronous active-high reset
    input  logic [WIDTH-1:0] data_in,  // Checker: received data; generator: tied to 0
    output logic [WIDTH-1:0] data_out  // Generator: PRBS word; checker: error word
);

    // -----------------------------------------------------------------------
    // Internal signals
    // -----------------------------------------------------------------------
    logic [POLY_LENGTH-1:0] prbs_reg;   // Current LFSR state
    logic [POLY_LENGTH-1:0] prbs_next;  // LFSR state after WIDTH steps
    logic [WIDTH-1:0]       gen_bits;   // Expected/generated PRBS word

    // -----------------------------------------------------------------------
    // Combinational PRBS generation: WIDTH LFSR steps per clock
    // -----------------------------------------------------------------------
    always_comb begin
        logic [POLY_LENGTH-1:0] lfsr;
        logic                   fb;

        lfsr = prbs_reg;
        for (int i = 0; i < WIDTH; i++) begin
            fb       = lfsr[POLY_LENGTH-1] ^ lfsr[POLY_TAP-1];
            lfsr     = {fb, lfsr[POLY_LENGTH-1:1]};
            gen_bits[i] = fb;
        end
        prbs_next = lfsr;
    end

    // -----------------------------------------------------------------------
    // Sequential logic: LFSR state and output register
    // -----------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_reg <= '1;
            data_out <= '1;
        end else begin
            prbs_reg <= prbs_next;
            if (CHECK_MODE != 0) begin
                // Checker: XOR received data with expected PRBS
                data_out <= data_in ^ gen_bits;
            end else begin
                // Generator: output the PRBS pattern
                data_out <= gen_bits;
            end
        end
    end

endmodule
