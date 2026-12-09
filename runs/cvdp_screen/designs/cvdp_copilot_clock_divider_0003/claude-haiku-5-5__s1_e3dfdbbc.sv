module clock_divider (
    input  logic       clk,      // Primary input clock
    input  logic       rst_n,    // Active-low asynchronous reset
    input  logic [1:0] sel,      // 00: /2, 01: /4, 10: /8, others: output held low
    output logic       clk_out   // Divided clock output
);

    // Free-running counter. Bit k toggles with period 2^(k+1) cycles,
    // giving a 50% duty-cycle output for each division factor.
    logic [2:0] cnt;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            cnt <= 3'b000;
        else
            cnt <= cnt + 3'd1;
    end

    // Select the appropriate counter bit; hold output low for invalid sel values.
    always_comb begin
        case (sel)
            2'b00:   clk_out = cnt[0];  // divide by 2
            2'b01:   clk_out = cnt[1];  // divide by 4
            2'b10:   clk_out = cnt[2];  // divide by 8
            default: clk_out = 1'b0;    // out-of-range sel
        endcase
    end

endmodule
