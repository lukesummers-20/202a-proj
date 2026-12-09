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

    // Register state: index k-1 holds stage k (stage 1 = index 0)
    logic [POLY_LENGTH-1:0] state_q;
    logic [POLY_LENGTH-1:0] state_d;
    logic [WIDTH-1:0]       out_d;

    // Combinational evaluation of WIDTH sequential steps
    logic [POLY_LENGTH-1:0] tmp;
    logic [POLY_LENGTH:0]   shifted;
    logic                   fb;
    logic                   ins;

    always_comb begin
        int i;
        tmp = state_q;
        for (i = 0; i < WIDTH; i++) begin
            fb  = tmp[POLY_TAP-1] ^ tmp[POLY_LENGTH-1];
            if (CHECK_MODE != 0)
                ins = data_in[i];
            else
                ins = fb;
            shifted = {tmp, ins};
            tmp = shifted[POLY_LENGTH-1:0];
            if (CHECK_MODE != 0)
                out_d[i] = fb ^ data_in[i];
            else
                out_d[i] = fb;
        end
        state_d = tmp;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state_q  <= '1;
            data_out <= '1;
        end else begin
            state_q  <= state_d;
            data_out <= out_d;
        end
    end

endmodule
