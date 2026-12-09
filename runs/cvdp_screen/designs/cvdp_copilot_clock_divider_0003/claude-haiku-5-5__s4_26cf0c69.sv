module clock_divider (
    input  logic       clk,      // Primary input clock
    input  logic       rst_n,    // Active-low asynchronous reset
    input  logic [1:0] sel,      // 00: /2, 01: /4, 10: /8
    output logic       clk_out   // Divided clock output
);

    logic [2:0] cnt;      // Cycle counter
    logic [2:0] tc;       // Terminal count (half-period - 1 in clk cycles)
    logic       valid;    // Valid selection flag

    // Terminal count: number of input cycles per output half-period minus one
    always_comb begin
        case (sel)
            2'b00:   tc = 3'd0;   // Divide by 2: toggle every 1 cycle
            2'b01:   tc = 3'd1;   // Divide by 4: toggle every 2 cycles
            2'b10:   tc = 3'd3;   // Divide by 8: toggle every 4 cycles
            default: tc = 3'd0;
        endcase
        valid = (sel == 2'b00) || (sel == 2'b01) || (sel == 2'b10);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 3'd0;
            clk_out <= 1'b0;
        end
        else if (!valid) begin
            // Out-of-range sel: hold output low until a valid sel is applied
            cnt     <= 3'd0;
            clk_out <= 1'b0;
        end
        else if (cnt == tc) begin
            cnt     <= 3'd0;
            clk_out <= ~clk_out;
        end
        else begin
            cnt     <= cnt + 3'd1;
        end
    end

endmodule
