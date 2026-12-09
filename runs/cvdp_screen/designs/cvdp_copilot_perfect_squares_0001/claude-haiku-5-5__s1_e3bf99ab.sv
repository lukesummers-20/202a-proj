module perfect_squares_generator (
    input  logic        clk,
    input  logic        reset,   // asynchronous, active-high
    output logic [31:0] sqr_o
);

    // Internal base counter: sqr_o always equals base^2
    logic [31:0] base;
    logic        sat;            // set once sqr_o has saturated

    // Next square: (base+1)^2 = base^2 + 2*base + 1
    logic [33:0] step;
    logic [33:0] nxt;
    assign step = {1'b0, base, 1'b1};          // 2*base + 1
    assign nxt  = {2'b00, sqr_o} + step;       // wide sum to detect overflow

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            base  <= 32'd1;
            sqr_o <= 32'd1;
            sat   <= 1'b0;
        end
        else if (!sat) begin
            if (nxt > 34'h0_FFFF_FFFF) begin
                // Saturate at maximum 32-bit value and stop advancing
                sqr_o <= 32'hFFFF_FFFF;
                sat   <= 1'b1;
            end
            else begin
                sqr_o <= nxt[31:0];
                base  <= base + 32'd1;
            end
        end
    end

endmodule
