module palindrome_detect #(
parameter N=3
) (
input  logic clk,
input  logic reset,
input  logic bit_stream,
output logic palindrome_detected
);

    // Shift register holding the most recent N bits
    logic [N-1:0] shift_reg;
    // Window including the incoming bit
    logic [N-1:0] next_reg;
    // Counts received bits (saturates at N) so partial windows are ignored after reset
    logic [$clog2(N+1)-1:0] cnt;
    logic is_pal;

    assign next_reg = {shift_reg[N-2:0], bit_stream};

    // Palindrome check on the new window: bit i must equal bit (N-1-i)
    always_comb begin
        is_pal = 1'b1;
        for (int i = 0; i < N/2; i++) begin
            if (next_reg[i] !== next_reg[N-1-i])
                is_pal = 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            shift_reg          <= '0;
            cnt                <= '0;
            palindrome_detected <= 1'b0;
        end else begin
            shift_reg <= next_reg;
            if (cnt < N)
                cnt <= cnt + 1'b1;
            // Only flag once a full N-bit window has been received
            palindrome_detected <= (cnt >= N-1) && is_pal;
        end
    end

endmodule
