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

    // Stage k (1..POLY_LENGTH) is stored in bit k-1 of the state vector.
    logic [POLY_LENGTH-1:0] state_q;
    logic [POLY_LENGTH-1:0] state_d;
    logic [POLY_LENGTH-1:0] s_tmp;
    logic [WIDTH-1:0]       out_d;
    logic                   fb_v;
    logic                   ins_v;

    always_comb begin
        s_tmp = state_q;
        out_d = '0;
        fb_v  = 1'b0;
        ins_v = 1'b0;
        for (int i = 0; i < WIDTH; i++) begin
            // Feedback: XOR of stage POLY_TAP and stage POLY_LENGTH
            fb_v = s_tmp[POLY_TAP-1] ^ s_tmp[POLY_LENGTH-1];
            // Inserted bit
            if (CHECK_MODE != 0) begin
                ins_v = data_in[i];
            end else begin
                ins_v = fb_v;
            end
            // Shift by one stage (top bit discarded automatically by width)
            s_tmp = s_tmp << 1;
            s_tmp[0] = ins_v;
            // Output bit
            if (CHECK_MODE != 0) begin
                out_d[i] = fb_v ^ data_in[i];
            end else begin
                out_d[i] = fb_v;
            end
        end
        state_d = s_tmp;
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
