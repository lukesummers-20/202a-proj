module perfect_squares_generator (
    input  logic        clk,    // Positive-edge clock
    input  logic        reset,  // Asynchronous, active-high reset
    output logic [31:0] sqr_o   // Current perfect square
);

    // Root (base) counter: sqr_o always equals root^2 while not saturated
    logic [31:0] root;

    // Wide sum used for overflow detection
    logic [63:0] next_sq;
    logic [63:0] odd_inc;

    // (root+1)^2 - root^2 = 2*root + 1
    assign odd_inc = {31'd0, root, 1'b1};

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            root  <= 32'd1;
            sqr_o <= 32'd1;
        end else begin
            next_sq = {32'd0, sqr_o} + odd_inc;

            if (next_sq > 64'h0000_0000_FFFF_FFFF) begin
                // Saturate at maximum 32-bit value; root is held
                sqr_o <= 32'hFFFF_FFFF;
            end else begin
                sqr_o <= next_sq[31:0];
                root  <= root + 32'd1;
            end
        end
    end

endmodule
