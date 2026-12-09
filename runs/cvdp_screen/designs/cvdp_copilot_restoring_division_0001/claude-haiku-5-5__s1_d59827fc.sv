module restoring_division #(
    parameter WIDTH = 6
) (
    input  logic             clk,
    input  logic             rst,       // active-low asynchronous reset
    input  logic             start,
    input  logic [WIDTH-1:0] dividend,
    input  logic [WIDTH-1:0] divisor,
    output logic [WIDTH-1:0] quotient,
    output logic [WIDTH-1:0] remainder,
    output logic             valid
);

    // Internal registers
    logic [WIDTH-1:0]                dvd_reg;   // registered dividend (shifted each iteration)
    logic [WIDTH-1:0]                dvs_reg;   // registered divisor
    logic [WIDTH:0]                  rem_reg;   // partial remainder (WIDTH+1 bits to hold shifted value)
    logic [WIDTH-1:0]                quo_reg;   // quotient being built
    logic [$clog2(WIDTH+1)-1:0]      cnt;       // iteration counter
    logic                            busy;      // division in progress

    // Combinational datapath for one iteration
    logic [WIDTH:0] shifted;
    logic [WIDTH:0] diff;
    logic [WIDTH:0] nrem;
    logic           qbit;
    logic           ge;

    always_comb begin
        // Shift remainder left and append the next MSB of the dividend
        shifted = {rem_reg[WIDTH-1:0], dvd_reg[WIDTH-1]};
        // Trial subtraction
        diff    = shifted - {1'b0, dvs_reg};
        // Non-negative result => quotient bit 1, keep difference
        // Negative result     => quotient bit 0, restore original shifted value
        ge      = (shifted >= {1'b0, dvs_reg});
        qbit    = ge;
        nrem    = ge ? diff : shifted;
    end

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            dvd_reg   <= '0;
            dvs_reg   <= '0;
            rem_reg   <= '0;
            quo_reg   <= '0;
            cnt       <= '0;
            busy      <= 1'b0;
            quotient  <= '0;
            remainder <= '0;
            valid     <= 1'b0;
        end
        else begin
            valid <= 1'b0;

            if (start && !busy) begin
                // Initialization: register inputs, clear remainder
                dvd_reg <= dividend;
                dvs_reg <= divisor;
                rem_reg <= '0;
                quo_reg <= '0;
                cnt     <= '0;
                busy    <= 1'b1;
            end
            else if (busy) begin
                // One shift-and-subtract iteration
                rem_reg <= nrem;
                quo_reg <= (quo_reg << 1) | {{(WIDTH-1){1'b0}}, qbit};
                dvd_reg <= dvd_reg << 1;

                if (cnt == WIDTH-1) begin
                    // Final iteration: publish results
                    busy      <= 1'b0;
                    valid     <= 1'b1;
                    quotient  <= (quo_reg << 1) | {{(WIDTH-1){1'b0}}, qbit};
                    remainder <= nrem[WIDTH-1:0];
                    cnt       <= '0;
                end
                else begin
                    cnt <= cnt + 1'b1;
                end
            end
        end
    end

endmodule
