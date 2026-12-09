module freq_divbyfrac (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Fractionally divided clock (3.5x period)
);

    // One output period = 7 half clock steps (3.5 input clock cycles)
    // High for the first 3 half steps, low for the next 4 half steps.
    localparam MUL2_DIV_CLK = 7;

    // Cycle counter (counts full clk cycles modulo 7, i.e. 14 half steps
    // which covers two output periods)
    reg [2:0] cnt;
    wire [2:0] cnt_nxt;

    // Intermediate clocks
    reg clk_p;   // updated on posedge of clk
    reg clk_n;   // updated on negedge of clk

    assign cnt_nxt = (cnt == MUL2_DIV_CLK - 1) ? 3'd0 : cnt + 3'd1;

    // Posedge counter and posedge-generated pulses
    // clk_p is high over half steps [0,2) and [8,10) of each 14-half-step window
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt  <= 3'd0;
            clk_p <= 1'b0;
        end else begin
            cnt <= cnt_nxt;
            if (cnt_nxt == 3'd0 || cnt_nxt == 3'd4)
                clk_p <= 1'b1;
            else if (cnt_nxt == 3'd1 || cnt_nxt == 3'd5)
                clk_p <= 1'b0;
        end
    end

    // Negedge-generated pulses (half a source clock cycle shifted)
    // clk_n is high over half steps [1,3) and [7,9) of each 14-half-step window
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_n <= 1'b0;
        end else begin
            if (cnt == 3'd0 || cnt == 3'd3)
                clk_n <= 1'b1;
            else if (cnt == 3'd1 || cnt == 3'd4)
                clk_n <= 1'b0;
        end
    end

    // Logically OR the two intermediate clocks to form the final output
    assign clk_div = clk_p | clk_n;

endmodule
