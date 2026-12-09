module palindrome_detect #(
parameter N=3
) (
input  logic clk,
input  logic reset,
input  logic bit_stream,
output logic palindrome_detected
);

    // Width of the sample counter (counts 0..N)
    localparam int CNT_W = $clog2(N+1);

    logic [N-1:0]     window;      // Shift register holding the last N bits
    logic [N-1:0]     next_window; // Window including the current bit
    logic [CNT_W-1:0] fill;        // Number of valid bits received (saturates at N)
    logic             is_pal;      // Combinational palindrome check on next_window
    logic             window_valid;

    assign next_window  = {window[N-2:0], bit_stream};
    assign window_valid = (fill >= (N-1));

    // Palindrome check: bit i must equal bit N-1-i for all i
    always_comb begin
        is_pal = 1'b1;
        for (int i = 0; i < N/2; i++) begin
            if (next_window[i] != next_window[N-1-i])
                is_pal = 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            window              <= '0;
            fill                <= '0;
            palindrome_detected <= 1'b0;
        end
        else begin
            window <= next_window;

            if (fill < N)
                fill <= fill + 1'b1;

            palindrome_detected <= window_valid & is_pal;
        end
    end

endmodule
