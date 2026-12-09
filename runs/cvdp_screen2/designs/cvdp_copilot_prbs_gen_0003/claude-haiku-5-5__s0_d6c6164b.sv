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

    logic [POLY_LENGTH-1:0] sr_cur;
    logic [POLY_LENGTH-1:0] sr_nxt;
    logic [WIDTH-1:0]       out_nxt;
    logic                   step_fb;
    logic                   step_ins;

    // Combinational computation of WIDTH sequential steps
    always_comb begin
        sr_nxt = sr_cur;
        out_nxt = '0;
        step_fb = 1'b0;
        step_ins = 1'b0;
        for (int i = 0; i < WIDTH; i++) begin
            step_fb = sr_nxt[POLY_TAP-1] ^ sr_nxt[POLY_LENGTH-1];
            if (CHECK_MODE != 0) begin
                step_ins = data_in[i];
                out_nxt[i] = step_fb ^ data_in[i];
            end else begin
                step_ins = step_fb;
                out_nxt[i] = step_fb;
            end
            sr_nxt = sr_nxt << 1;
            sr_nxt[0] = step_ins;
        end
    end

    // Sequential state and output registers
    always_ff @(posedge clk) begin
        if (rst) begin
            sr_cur   <= '1;
            data_out <= '1;
        end else begin
            sr_cur   <= sr_nxt;
            data_out <= out_nxt;
        end
    end

endmodule
