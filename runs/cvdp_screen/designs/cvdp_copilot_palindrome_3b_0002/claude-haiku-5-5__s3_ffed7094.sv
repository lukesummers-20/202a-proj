module palindrome_detect #(
parameter N=3
) (
input clk,
input reset,
input bit_stream,
output palindrome_detected
);

    // Shift register holding the last N received bits
    logic [N-1:0] shift_reg;

    // Counts received bits (saturates at N) so that a full window is required
    logic [$clog2(N+1)-1:0] count;

    // Palindrome comparison result
    logic is_palindrome;

    always_ff @(posedge clk) begin
        if (reset) begin
            shift_reg <= '0;
            count     <= '0;
        end
        else begin
            shift_reg <= {shift_reg[N-2:0], bit_stream};
            if (count < N)
                count <= count + 1'b1;
        end
    end

    always_comb begin
        is_palindrome = 1'b1;
        for (int i = 0; i < N/2; i++) begin
            if (shift_reg[i] != shift_reg[N-1-i])
                is_palindrome = 1'b0;
        end
    end

    assign palindrome_detected = (count == N) && is_palindrome;

endmodule
