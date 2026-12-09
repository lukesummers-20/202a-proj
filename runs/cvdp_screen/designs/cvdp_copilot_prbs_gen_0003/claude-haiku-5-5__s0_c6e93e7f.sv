// File: rtl/cvdp_prbs_gen.sv
// Description: Configurable PRBS (LFSR-based) generator and checker.
//   CHECK_MODE = 0 : Generator. data_out carries the generated PRBS pattern.
//   CHECK_MODE = 1 : Checker.   data_out = data_in XOR locally generated PRBS.
//                               Any non-zero bit indicates a mismatch.
// Polynomial  : taps at POLY_LENGTH and POLY_TAP (1-indexed register positions).
//               Feedback bit = reg[POLY_LENGTH-1] ^ reg[POLY_TAP-1], inserted at MSB
//               on a right shift. Each clock produces WIDTH serial LFSR steps.
// Seed        : All ones on reset.
// Latency     : One clock cycle from input to output (registered output).

module cvdp_prbs_gen #(
    parameter integer CHECK_MODE = 0,   // 0: generator, 1: checker
    parameter integer POLY_LENGTH = 31, // number of LFSR stages
    parameter integer POLY_TAP    = 3,  // tap position XORed with POLY_LENGTH
    parameter integer WIDTH       = 16  // data bus width
)(
    input  logic             clk,
    input  logic             rst,       // synchronous, active high
    input  logic [WIDTH-1:0] data_in,   // checker input; tied to 0 in generator mode
    output logic [WIDTH-1:0] data_out   // PRBS pattern (gen) or error vector (check)
);

    // LFSR state register
    logic [POLY_LENGTH-1:0] prbs_reg;
    logic [POLY_LENGTH-1:0] prbs_next;
    logic [WIDTH-1:0]       prbs_bits;   // serially generated PRBS bits for this cycle

    // Combinational generation of WIDTH serial LFSR steps
    always_comb begin
        logic [POLY_LENGTH-1:0] tmp;
        logic                   fb;
        tmp = prbs_reg;
        for (int i = 0; i < WIDTH; i++) begin
            fb = tmp[POLY_LENGTH-1] ^ tmp[POLY_TAP-1];
            prbs_bits[i] = fb;
            tmp = {fb, tmp[POLY_LENGTH-1:1]};
        end
        prbs_next = tmp;
    end

    // Sequential state and output update
    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_reg <= {POLY_LENGTH{1'b1}};
            data_out <= {WIDTH{1'b1}};
        end else begin
            prbs_reg <= prbs_next;
            if (CHECK_MODE == 0) begin
                data_out <= prbs_bits;
            end else begin
                data_out <= data_in ^ prbs_bits;
            end
        end
    end

endmodule
