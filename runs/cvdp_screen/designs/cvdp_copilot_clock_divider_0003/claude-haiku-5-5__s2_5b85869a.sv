module clock_divider (
    input  logic       clk,      // Primary clock input
    input  logic       rst_n,    // Active-low asynchronous reset
    input  logic [1:0] sel,      // 00: /2, 01: /4, 10: /8
    output logic       clk_out   // Divided clock output
);

    // Counter counts clock cycles per output half-period
    logic [2:0] cnt;
    logic [2:0] half_minus1;     // (division factor / 2) - 1 : terminal count
    logic       valid;

    // Decode sel into the terminal count for each supported division factor
    always_comb begin
        valid       = 1'b1;
        half_minus1 = 3'd0;
        case (sel)
            2'b00:   half_minus1 = 3'd0;   // divide by 2 -> toggle every 1 cycle
            2'b01:   half_minus1 = 3'd1;   // divide by 4 -> toggle every 2 cycles
            2'b10:   half_minus1 = 3'd3;   // divide by 8 -> toggle every 4 cycles
            default: begin
                half_minus1 = 3'd0;
                valid       = 1'b0;        // out-of-range sel: hold output low
            end
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 3'd0;
            clk_out <= 1'b0;
        end
        else if (!valid) begin
            cnt     <= 3'd0;
            clk_out <= 1'b0;
        end
        else if (cnt >= half_minus1) begin
            cnt     <= 3'd0;
            clk_out <= ~clk_out;
        end
        else begin
            cnt     <= cnt + 3'd1;
        end
    end

endmodule
