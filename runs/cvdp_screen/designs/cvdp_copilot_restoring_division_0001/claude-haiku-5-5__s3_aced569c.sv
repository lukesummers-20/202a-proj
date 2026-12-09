module restoring_division #(
    parameter WIDTH = 6
)(
    input  logic             clk,
    input  logic             rst,        // active-low asynchronous reset
    input  logic             start,
    input  logic [WIDTH-1:0] dividend,
    input  logic [WIDTH-1:0] divisor,
    output logic [WIDTH-1:0] quotient,
    output logic [WIDTH-1:0] remainder,
    output logic             valid
);

    localparam CNT_W = (WIDTH > 1) ? $clog2(WIDTH) : 1;

    // Internal registers
    logic [WIDTH-1:0]   dvd_reg;   // registered dividend (shifted left each iteration)
    logic [WIDTH-1:0]   dsr_reg;   // registered divisor
    logic [WIDTH-1:0]   q_reg;     // quotient being built
    logic [WIDTH:0]     rem_reg;   // partial remainder (WIDTH+1 bits to hold shifted value)
    logic [CNT_W-1:0]   cnt;       // iteration counter
    logic               busy;      // division in progress

    // Combinational datapath for one iteration
    logic [WIDTH:0]    shifted_w;   // remainder shifted left, MSB of dividend appended
    logic [WIDTH+1:0]  diff_w;      // shifted - divisor (with sign bit)
    logic              neg_w;       // MSB of subtraction result
    logic              qbit_w;      // quotient bit for this step
    logic [WIDTH:0]    rem_next_w;  // remainder after this step
    logic [WIDTH:0]    q_shift_w;   // {q_reg, qbit}

    always_comb begin
        shifted_w  = {rem_reg[WIDTH-1:0], dvd_reg[WIDTH-1]};
        diff_w     = {1'b0, shifted_w} - {2'b0, dsr_reg};
        neg_w      = diff_w[WIDTH+1];
        qbit_w     = ~neg_w;
        rem_next_w = neg_w ? shifted_w : diff_w[WIDTH:0];
        q_shift_w  = {q_reg, qbit_w};
    end

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            quotient  <= '0;
            remainder <= '0;
            valid     <= 1'b0;
            dvd_reg   <= '0;
            dsr_reg   <= '0;
            q_reg     <= '0;
            rem_reg   <= '0;
            cnt       <= '0;
            busy      <= 1'b0;
        end else begin
            valid <= 1'b0;

            if (start && !busy) begin
                // Initialization
                dvd_reg <= dividend;
                dsr_reg <= divisor;
                q_reg   <= '0;
                rem_reg <= '0;
                cnt     <= '0;
                busy    <= 1'b1;
            end else if (busy) begin
                // Shift and subtract iteration
                dvd_reg <= dvd_reg << 1;
                q_reg   <= q_shift_w[WIDTH-1:0];
                rem_reg <= rem_next_w;
                cnt     <= cnt + 1'b1;

                if (cnt == WIDTH-1) begin
                    // Completion: latch final results
                    busy      <= 1'b0;
                    valid     <= 1'b1;
                    quotient  <= q_shift_w[WIDTH-1:0];
                    remainder <= rem_next_w[WIDTH-1:0];
                end
            end
        end
    end

endmodule
