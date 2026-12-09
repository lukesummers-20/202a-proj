// cvdp_prbs_gen
// PRBS generator (CHECK_MODE = 0) and checker (CHECK_MODE = 1).
// The LFSR register is indexed [1:POLY_LENGTH], with bit 1 as the MSB.
// Feedback bit = prbs[POLY_TAP] ^ prbs[POLY_LENGTH].
// Each step shifts the register right and inserts the feedback bit at the MSB.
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

    logic [1:POLY_LENGTH] prbs_reg;
    logic [1:POLY_LENGTH] prbs_next;
    logic [WIDTH-1:0]     prbs_xor_b;

    always_comb begin
        logic [1:POLY_LENGTH] cur;
        logic                 fb;
        logic                 msb;

        cur        = prbs_reg;
        prbs_xor_b = '0;

        for (int i = 0; i < WIDTH; i++) begin
            // Feedback bit: XOR of the tap bit and the last bit.
            fb            = cur[POLY_TAP] ^ cur[POLY_LENGTH];
            prbs_xor_b[i] = fb ^ data_in[i];

            // Generator mode feeds back the computed bit.
            // Checker mode loads the incoming data bit.
            msb = (CHECK_MODE == 0) ? fb : data_in[i];

            if (POLY_LENGTH > 1)
                cur = {msb, cur[1:POLY_LENGTH-1]};
            else
                cur = msb;
        end

        prbs_next = cur;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prbs_reg <= {POLY_LENGTH{1'b1}};
            data_out <= {WIDTH{1'b1}};
        end else begin
            prbs_reg <= prbs_next;
            data_out <= prbs_xor_b;
        end
    end

endmodule
