module clock_divider (
    input  logic       clk,      // Primary input clock
    input  logic       rst_n,    // Active-low asynchronous reset
    input  logic [1:0] sel,      // 00: /2, 01: /4, 10: /8
    output logic       clk_out   // Divided clock output
);

    // Terminal count: number of clk cycles per output half-period minus 1
    //   /2 -> toggle every 1 cycle  -> term = 0
    //   /4 -> toggle every 2 cycles -> term = 1
    //   /8 -> toggle every 4 cycles -> term = 3
    logic [2:0] term;
    logic [2:0] cnt;
    logic       valid;

    always_comb begin
        case (sel)
            2'b00:   term = 3'd0;
            2'b01:   term = 3'd1;
            2'b10:   term = 3'd3;
            default: term = 3'd0;
        endcase
    end

    assign valid = (sel != 2'b11);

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
        else if (cnt == term) begin
            cnt     <= 3'd0;
            clk_out <= ~clk_out;
        end
        else begin
            cnt     <= cnt + 3'd1;
        end
    end

endmodule
