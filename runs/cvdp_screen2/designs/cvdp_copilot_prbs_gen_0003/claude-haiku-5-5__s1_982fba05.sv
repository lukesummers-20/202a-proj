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

    logic [POLY_LENGTH-1:0] sr;
    logic [POLY_LENGTH-1:0] sr_next;
    logic [WIDTH-1:0]       out_next;

    always_comb begin
        logic [POLY_LENGTH-1:0] s;
        logic fb;
        logic ins;
        s = sr;
        for (int i = 0; i < WIDTH; i++) begin
            fb = s[POLY_TAP-1] ^ s[POLY_LENGTH-1];
            if (CHECK_MODE == 0) begin
                ins = fb;
                out_next[i] = fb;
            end else begin
                ins = data_in[i];
                out_next[i] = fb ^ data_in[i];
            end
            s = (s << 1);
            s[0] = ins;
        end
        sr_next = s;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sr       <= '1;
            data_out <= '1;
        end else begin
            sr       <= sr_next;
            data_out <= out_next;
        end
    end

endmodule
