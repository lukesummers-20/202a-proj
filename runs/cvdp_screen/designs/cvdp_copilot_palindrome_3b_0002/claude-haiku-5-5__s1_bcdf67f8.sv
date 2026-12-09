module palindrome_detect #(
parameter N=3
) (
input clk,
input reset,
input bit_stream,
output logic palindrome_detected
);

    // Number of bits needed to count up to N
    localparam int CNT_W = $clog2(N+1);

    logic [N-1:0]     shift_reg;   // sliding window of the most recent N bits
    logic [CNT_W-1:0] bit_cnt;     // number of valid bits received since reset (saturates at N)
    logic [N-1:0]     next_window;
    logic             is_pal;

    // Window including the bit arriving this cycle (newest bit at LSB)
    assign next_window = {shift_reg[N-2:0], bit_stream};

    // Palindrome check: bit i must equal bit (N-1-i) for all i
    always_comb begin
        is_pal = 1'b1;
        for (int i = 0; i < N/2; i++) begin
            if (next_window[i] != next_window[N-1-i])
                is_pal = 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            shift_reg          <= '0;
            bit_cnt            <= '0;
            palindrome_detected <= 1'b0;
        end
        else begin
            shift_reg <= next_window;

            // Saturating counter of received bits
            if (bit_cnt < N)
                bit_cnt <= bit_cnt + 1'b1;

            // Only report once a full N-bit window has been received
            palindrome_detected <= (bit_cnt >= N-1) && is_pal;
        end
    end

endmodule
