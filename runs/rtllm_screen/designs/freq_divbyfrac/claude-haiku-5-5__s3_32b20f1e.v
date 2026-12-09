module freq_divbyfrac (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Fractionally divided clock (3.5x)
);

    localparam MUL2_DIV_CLK = 7;  // Number of half-clock steps per output period

    reg [2:0] cnt;        // Clock-cycle counter (mod 7)
    reg       clk_pos;    // Pulse generated on positive clock edge
    reg       clk_neg;    // Pulse generated on negative clock edge

    wire [2:0] cnt_nxt = (cnt == MUL2_DIV_CLK-1) ? 3'd0 : cnt + 3'd1;

    // Counter and positive-edge generated pulse
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 3'd0;
            clk_pos <= 1'b0;
        end else begin
            cnt     <= cnt_nxt;
            // High during cycles 0 and 4 of the 7-cycle super-period
            clk_pos <= (cnt_nxt == 3'd0) || (cnt_nxt == 3'd4);
        end
    end

    // Negative-edge generated pulse (extends output by half a source cycle)
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_neg <= 1'b0;
        end else begin
            // Rises at half-steps 0 and 3, falls at the following negedge
            clk_neg <= (cnt == 3'd0) || (cnt == 3'd3);
        end
    end

    // Combine the two intermediate clocks
    assign clk_div = clk_pos | clk_neg;

endmodule
