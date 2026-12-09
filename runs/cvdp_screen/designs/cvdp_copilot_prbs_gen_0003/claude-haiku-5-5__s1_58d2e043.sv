// ============================================================================
// Module: cvdp_prbs_gen
// Description: Configurable PRBS (LFSR-based) generator and checker.
//
//   CHECK_MODE = 0 : Generator. data_out carries the PRBS pattern.
//   CHECK_MODE = 1 : Checker.   data_out = data_in XOR expected PRBS.
//                               Any non-zero bit indicates a mismatch.
//
// LFSR structure:
//   - Shift register of POLY_LENGTH bits, reset to all ones.
//   - Feedback bit = prbs[POLY_LENGTH-1] XOR prbs[POLY_TAP-1]
//     (1-based polynomial positions POLY_LENGTH and POLY_TAP).
//   - On each shift, the register shifts right and the feedback bit is
//     inserted at the MSB.
//   - WIDTH PRBS bits are produced per clock, one shift per bit,
//     bit 0 being produced first.
//
// Example: x^31 + x^3 + 1 -> POLY_LENGTH = 31, POLY_TAP = 3.
//
// Timing: outputs are registered, giving one clock cycle of latency.
// Reset is synchronous and active high.
// ============================================================================

module cvdp_prbs_gen #(
    parameter integer CHECK_MODE = 0,   // 0: generator, 1: checker
    parameter integer POLY_LENGTH = 31, // Number of LFSR stages
    parameter integer POLY_TAP    = 3,  // Tap position (1-based) XORed with POLY_LENGTH
    parameter integer WIDTH       = 16  // data_in / data_out width
) (
    input  logic             clk,      // Rising-edge clock
    input  logic             rst,      // Synchronous active-high reset
    input  logic [WIDTH-1:0] data_in,  // Checker: received data. Generator: tied to 0
    output logic [WIDTH-1:0] data_out  // Generator: PRBS. Checker: error vector
);

    // -------------------------------------------------------------------------
    // Parameter sanity checks (elaboration-time)
    // -------------------------------------------------------------------------
    generate
        if (POLY_TAP < 1 || POLY_TAP > POLY_LENGTH) begin : g_param_chk
            $error("cvdp_prbs_gen: POLY_TAP must satisfy 1 <= POLY_TAP <= POLY_LENGTH");
        end
        if (WIDTH < 1) begin : g_width_chk
            $error("cvdp_prbs_gen: WIDTH must be a positive integer");
        end
        if (POLY_LENGTH < 1) begin : g_len_chk
            $error("cvdp_prbs_gen: POLY_LENGTH must be a positive integer");
        end
    endgenerate

    // -------------------------------------------------------------------------
    // PRBS state
    // -------------------------------------------------------------------------
    logic [POLY_LENGTH-1:0] prbs_reg;   // LFSR state register
    logic [POLY_LENGTH-1:0] prbs_next;  // LFSR state after WIDTH shifts
    logic [WIDTH-1:0]       prbs_bits;  // PRBS bits produced this cycle
    logic [WIDTH-1:0]       result;     // Value to be registered on data_out

    // -------------------------------------------------------------------------
    // Combinational: produce WIDTH PRBS bits by stepping the LFSR WIDTH times
    // -------------------------------------------------------------------------
    always_comb begin : prbs_step
        logic [POLY_LENGTH-1:0] state;
        logic                   fb;
        integer                 i;

        state = prbs_reg;
        for (i = 0; i < WIDTH; i = i + 1) begin
            fb = state[POLY_LENGTH-1] ^ state[POLY_TAP-1];
            prbs_bits[i] = fb;
            state = {fb, state[POLY_LENGTH-1:1]};
        end
        prbs_next = state;
    end

    // -------------------------------------------------------------------------
    // Result selection
    //   Generator: output the PRBS bits.
    //   Checker  : output the bitwise XOR of input and expected PRBS.
    // -------------------------------------------------------------------------
    always_comb begin : result_sel
        if (CHECK_MODE == 0) begin
            result = prbs_bits;
        end else begin
            result = data_in ^ prbs_bits;
        end
    end

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin : seq_proc
        if (rst) begin
            prbs_reg <= {POLY_LENGTH{1'b1}};
            data_out <= {WIDTH{1'b1}};
        end else begin
            prbs_reg <= prbs_next;
            data_out <= result;
        end
    end

endmodule
