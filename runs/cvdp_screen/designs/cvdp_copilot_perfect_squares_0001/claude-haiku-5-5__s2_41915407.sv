module perfect_squares_generator (
    input  logic        clk,
    input  logic        reset,
    output logic [31:0] sqr_o
);

    localparam logic [31:0] SAT_VAL = 32'hFFFF_FFFF;

    // base_q holds the current root; invariant: sqr_o == base_q^2 unless saturated
    logic [31:0] base_q;
    logic [63:0] next_base;
    logic [63:0] next_sq;

    assign next_base = {32'd0, base_q} + 64'd1;
    assign next_sq   = next_base * next_base;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            base_q <= 32'd1;
            sqr_o  <= 32'd1;
        end
        else if (sqr_o != SAT_VAL) begin
            if (next_sq > {32'd0, SAT_VAL}) begin
                // Next square would overflow 32 bits: saturate
                sqr_o <= SAT_VAL;
            end
            else begin
                sqr_o  <= next_sq[31:0];
                base_q <= base_q + 32'd1;
            end
        end
    end

endmodule
