module palindrome_detect #(
parameter N=3
) (
input clk,
input reset,
input bit_stream,
output reg palindrome_detected
);

    // Shift register holding the most recent N bits (window[0] is the newest bit)
    logic [N-1:0] window;
    logic [N-1:0] window_next;

    // Counts received bits (saturates at N) so that a full window is required
    logic [$clog2(N+1)-1:0] count;
    logic [$clog2(N+1)-1:0] count_next;

    logic is_pal;

    assign window_next = {window[N-2:0], bit_stream};
    assign count_next  = (count == N) ? count : count + 1'b1;

    // Palindrome check on the next window: bit i must equal bit N-1-i
    always_comb begin
        is_pal = 1'b1;
        for (int i = 0; i < N/2; i++) begin
            if (window_next[i] != window_next[N-1-i])
                is_pal = 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            window              <= '0;
            count               <= '0;
            palindrome_detected <= 1'b0;
        end
        else begin
            window              <= window_next;
            count               <= count_next;
            palindrome_detected <= (count_next == N) && is_pal;
        end
    end

endmodule
