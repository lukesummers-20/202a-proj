module restoring_division #(
    parameter WIDTH = 6
) (
    input  logic              clk,
    input  logic              rst,       // active-low asynchronous reset
    input  logic              start,
    input  logic [WIDTH-1:0]  dividend,
    input  logic [WIDTH-1:0]  divisor,
    output logic [WIDTH-1:0]  quotient,
    output logic [WIDTH-1:0]  remainder,
    output logic              valid
);

    logic              busy;
    logic [WIDTH-1:0]  dvd_reg;
    logic [WIDTH-1:0]  dvs_reg;
    logic [WIDTH-1:0]  rem_reg;
    logic [WIDTH-1:0]  quo_reg;
    integer            cnt;

    logic [WIDTH:0]    shifted;
    logic [WIDTH:0]    diff;
    logic [WIDTH-1:0]  rem_next;
    logic [WIDTH-1:0]  quo_next;

    // Combinational iteration step
    always_comb begin
        // Shift remainder left and append the current dividend MSB
        shifted  = {rem_reg, dvd_reg[cnt]};
        // Trial subtraction; MSB indicates a negative result
        diff     = shifted - {1'b0, dvs_reg};
        // Restoring: keep shifted value on negative result, else take difference
        rem_next = diff[WIDTH] ? shifted[WIDTH-1:0] : diff[WIDTH-1:0];
        // Quotient bit is 1 when subtraction succeeded (MSB = 0)
        quo_next = quo_reg;
        quo_next[cnt] = ~diff[WIDTH];
    end

    // Sequential control and datapath
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            busy      <= 1'b0;
            valid     <= 1'b0;
            cnt       <= WIDTH - 1;
            dvd_reg   <= '0;
            dvs_reg   <= '0;
            rem_reg   <= '0;
            quo_reg   <= '0;
            quotient  <= '0;
            remainder <= '0;
        end else begin
            valid <= 1'b0;

            if (!busy) begin
                if (start) begin
                    busy    <= 1'b1;
                    dvd_reg <= dividend;
                    dvs_reg <= divisor;
                    rem_reg <= '0;
                    quo_reg <= '0;
                    cnt     <= WIDTH - 1;
                end
            end else begin
                rem_reg <= rem_next;
                quo_reg <= quo_next;

                if (cnt == 0) begin
                    busy      <= 1'b0;
                    valid     <= 1'b1;
                    quotient  <= quo_next;
                    remainder <= rem_next;
                    cnt       <= WIDTH - 1;
                end else begin
                    cnt <= cnt - 1;
                end
            end
        end
    end

endmodule
