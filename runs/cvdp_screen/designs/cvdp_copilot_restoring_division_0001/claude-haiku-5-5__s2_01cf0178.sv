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

    // Internal state
    logic [WIDTH-1:0]              dvd_reg;   // registered dividend (shifted each iteration)
    logic [WIDTH-1:0]              dvs_reg;   // registered divisor
    logic [WIDTH-1:0]              rem_reg;   // partial remainder (always < divisor < 2^WIDTH)
    logic [WIDTH-1:0]              quo_reg;   // quotient being built
    logic                          busy;      // division in progress
    logic [$clog2(WIDTH+1)-1:0]    cnt;       // iteration counter

    // Combinational iteration datapath
    logic [WIDTH:0]   shifted;   // {remainder, next dividend MSB}
    logic [WIDTH:0]   diff;      // shifted - divisor
    logic             ge;        // subtraction non-negative (MSB of diff is 0)
    logic [WIDTH-1:0] rem_next;
    logic [WIDTH-1:0] quo_next;

    always_comb begin
        shifted  = {rem_reg, dvd_reg[WIDTH-1]};
        diff     = shifted - {1'b0, dvs_reg};
        ge       = ~diff[WIDTH];
        // Restoring step: keep the subtraction result if non-negative,
        // otherwise restore the shifted remainder (quotient bit = 0).
        rem_next = ge ? diff[WIDTH-1:0] : shifted[WIDTH-1:0];
        quo_next = {quo_reg[WIDTH-2:0], ge};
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
            if (!busy) begin
                valid <= 1'b0;
                if (start) begin
                    // Initialization
                    dvd_reg <= dividend;
                    dvs_reg <= divisor;
                    rem_reg <= '0;
                    quo_reg <= '0;
                    cnt     <= '0;
                    busy    <= 1'b1;
                end
            end
            else begin
                // One shift-and-subtract iteration per clock
                rem_reg <= rem_next;
                quo_reg <= quo_next;
                dvd_reg <= {dvd_reg[WIDTH-2:0], 1'b0};
                cnt     <= cnt + 1'b1;

                if (cnt == WIDTH-1) begin
                    busy      <= 1'b0;
                    quotient  <= quo_next;
                    remainder <= rem_next;
                    valid     <= 1'b1;
                end
            end
        end
    end

endmodule
