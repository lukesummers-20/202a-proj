module freq_divbyfrac (
    input  wire clk,      // Input clock
    input  wire rst_n,    // Active-low asynchronous reset
    output wire clk_div   // Fractionally divided clock (3.5x)
);

    // Cycle counter (mod 7 over full input clock cycles = 2 output periods)
    reg [2:0] cnt;

    // Posedge-generated intermediate pulse
    reg pos_clk;
    // Negedge-generated intermediate (adjusted) pulse
    reg neg_clk;

    // Posedge domain: counter and positive-edge pulse
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 3'd0;
            pos_clk <= 1'b0;
        end else begin
            cnt <= (cnt == 3'd6) ? 3'd0 : cnt + 3'd1;

            // Pulse high during cycles 0 and 4 (one full clock cycle each)
            if (cnt == 3'd0)
                pos_clk <= 1'b1;
            else if (cnt == 3'd1)
                pos_clk <= 1'b0;
            else if (cnt == 3'd4)
                pos_clk <= 1'b1;
            else if (cnt == 3'd5)
                pos_clk <= 1'b0;
        end
    end

    // Negedge domain: half-cycle-shifted pulse
    // cnt has already been incremented at the preceding posedge, so at the
    // negedge following posedge k, cnt == (k+1) mod 7.
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            neg_clk <= 1'b0;
        end else begin
            if (cnt == 3'd1)
                neg_clk <= 1'b1;        // high from 0.5 to 1.5 cycles
            else if (cnt == 3'd2)
                neg_clk <= 1'b0;
            else if (cnt == 3'd4)
                neg_clk <= 1'b1;        // high from 3.5 to 4.5 cycles
            else if (cnt == 3'd5)
                neg_clk <= 1'b0;
        end
    end

    // Final fractional divided clock: OR of posedge and negedge pulses
    // Output high for 1.5 cycles, low for 2 cycles => period 3.5 cycles
    assign clk_div = pos_clk | neg_clk;

endmodule
