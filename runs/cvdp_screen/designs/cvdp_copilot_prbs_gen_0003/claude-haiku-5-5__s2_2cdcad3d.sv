// ============================================================================
// Module: cvdp_prbs_gen
// Description: Configurable PRBS (LFSR-based) generator and checker.
//
//   CHECK_MODE = 0 : Generator. data_out carries the generated PRBS bits.
//   CHECK_MODE = 1 : Checker. data_out = data_in XOR locally generated PRBS.
//                    Any non-zero bit indicates a mismatch.
//
// LFSR:
//   - POLY_LENGTH-bit shift register, reset to all ones.
//   - Feedback bit = prbs[POLY_LENGTH-1] XOR prbs[POLY_TAP-1]
//     (taps are given in 1-based polynomial positions, e.g. x^31 + x^3 + 1
//      -> POLY_LENGTH = 31, POLY_TAP = 3).
//   - Each step shifts the register right and inserts the feedback bit at
//     the MSB. WIDTH steps are performed per clock cycle, one per output bit
//     (bit 0 is produced first).
//
// Timing:
//   - All state updates occur on the rising edge of clk.
//   - Synchronous, active-high reset.
//   - One-clock-cycle latency from input to data_out.
//
// Constraints:
//   - POLY_LENGTH >= 2
//   - 1 <= POLY_TAP <= POLY_LENGTH
//   - WIDTH >= 1
// ============================================================================
module cvdp_prbs_gen #(
    parameter integer CHECK_MODE  = 0,   // 0: generator, 1: checker
    parameter integer POLY_LENGTH = 31,  // LFSR length (number of stages)
    parameter integer POLY_TAP    = 3,   // Tap position XORed with POLY_LENGTH
    parameter integer WIDTH       = 16   // Width of data_in / data_out
)(
    input  logic             clk,      // Rising-edge clock
    input  logic             rst,      // Synchronous active-high reset
    input  logic [WIDTH-1:0] data_in, // Checker input (tied to 0 in generator mode)
    output logic [WIDTH-1:0] data_out // Generated PRBS or error vector
);

    // --------------------------------------------------------------------
    // Internal signals
    // --------------------------------------------------------------------
    logic [POLY_LENGTH-1:0] prbs_reg;   // Current LFSR state
    logic [POLY_LENGTH-1:0] prbs_next;  // LFSR state after WIDTH steps
    logic [WIDTH-1:0]       gen_bits;   // Generated PRBS bits for this cycle

    // --------------------------------------------------------------------
    // Combinational LFSR: produce WIDTH PRBS bits and next state
    // --------------------------------------------------------------------
    always_comb begin
        logic [POLY_LENGTH-1:0] tmp;
        logic                   fb;

        tmp      = prbs_reg;
        gen_bits = '0;

        for (int i = 0; i < WIDTH; i++) begin
            fb         = tmp[POLY_LENGTH-1] ^ tmp[POLY_TAP-1];
            tmp        = {fb, tmp[POLY_LENGTH-1:1]};
            gen_bits[i] = fb;
        end

        prbs_next = tmp;
    end

    // --------------------------------------------------------------------
    // Sequential logic: state and output registers
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_reg <= '1;               // Seed: all ones
            data_out <= '1;               // Outputs reset to all ones
        end
        else begin
            prbs_reg <= prbs_next;

            if (CHECK_MODE == 0) begin
                // Generator mode: output the PRBS pattern
                data_out <= gen_bits;
            end
            else begin
                // Checker mode: non-zero bits indicate errors
                data_out <= data_in ^ gen_bits;
            end
        end
    end

endmodule
