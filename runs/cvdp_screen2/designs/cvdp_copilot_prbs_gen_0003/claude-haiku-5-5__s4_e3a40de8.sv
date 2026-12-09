module cvdp_prbs_gen #(
    parameter CHECK_MODE  = 0,   // 0 = generator, 1 = checker
    parameter POLY_LENGTH = 31,  // number of shift-register stages
    parameter POLY_TAP    = 3,   // tap stage, 1 <= POLY_TAP <= POLY_LENGTH
    parameter WIDTH       = 16   // bits produced / checked per clock
) (
    input  logic             clk,       // clock
    input  logic             rst,       // active-high synchronous reset
    input  logic [WIDTH-1:0] data_in,   // checker mode: received data; generator mode: held at 0
    output logic [WIDTH-1:0] data_out   // generator mode: PRBS word; checker mode: error bits (registered)
);

    // Stage k (1-based) is held in bit k-1 of 'state'.
    logic [POLY_LENGTH-1:0] state;
    logic [POLY_LENGTH-1:0] state_nxt;
    logic [WIDTH-1:0]       out_nxt;

    // Combinational multi-step evaluation (WIDTH steps per clock)
    logic [POLY_LENGTH-1:0] cur;
    logic [POLY_LENGTH:0]   tmp;
    logic                   fb;
    logic                   ins;

    always_comb begin
        cur     = state;
        out_nxt = '0;
        tmp     = '0;
        fb      = 1'b0;
        ins     = 1'b0;
        for (int i = 0; i < WIDTH; i++) begin
            fb = cur[POLY_TAP-1] ^ cur[POLY_LENGTH-1];
            if (CHECK_MODE != 0) begin
                ins          = data_in[i];
                out_nxt[i]   = fb ^ data_in[i];
            end else begin
                ins          = fb;
                out_nxt[i]   = fb;
            end
            // shift: new stage 1 = ins, new stage k = old stage k-1, old stage L discarded
            tmp = {cur, ins};
            cur = tmp[POLY_LENGTH-1:0];
        end
        state_nxt = cur;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= '1;
            data_out <= '1;
        end else begin
            state    <= state_nxt;
            data_out <= out_nxt;
        end
    end

endmodule
