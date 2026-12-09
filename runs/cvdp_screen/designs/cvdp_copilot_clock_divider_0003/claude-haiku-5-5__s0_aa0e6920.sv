module clock_divider (
    input  logic       clk,      // Primary input clock
    input  logic       rst_n,    // Active-low asynchronous reset
    input  logic [1:0] sel,      // 00: /2, 01: /4, 10: /8
    output logic       clk_out   // Divided clock output
);

    // Counter counts clock cycles between output toggles
    logic [1:0] cnt;
    logic [1:0] half_max;   // (division factor / 2) - 1
    logic       valid_sel;

    always_comb begin
        case (sel)
            2'b00:   half_max = 2'd0;  // Divide by 2: toggle every cycle
            2'b01:   half_max = 2'd1;  // Divide by 4: toggle every 2 cycles
            2'b10:   half_max = 2'd3;  // Divide by 8: toggle every 4 cycles
            default: half_max = 2'd0;  // Unused (output held low)
        endcase
        valid_sel = (sel == 2'b00) || (sel == 2'b01) || (sel == 2'b10);
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 2'd0;
            clk_out <= 1'b0;
        end
        else if (!valid_sel) begin
            cnt     <= 2'd0;
            clk_out <= 1'b0;
        end
        else if (cnt == half_max) begin
            cnt     <= 2'd0;
            clk_out <= ~clk_out;
        end
        else begin
            cnt     <= cnt + 2'd1;
        end
    end

endmodule
