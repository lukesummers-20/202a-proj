module dig_stopwatch #(
    parameter int CLK_FREQ = 50000000
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       start_stop,
    output logic [5:0] seconds,
    output logic [5:0] minutes,
    output logic       hour
);

    // Clock divider width (at least 1 bit)
    localparam int DIV_MAX = CLK_FREQ - 1;
    localparam int CW      = (CLK_FREQ > 1) ? $clog2(CLK_FREQ) : 1;

    logic [CW-1:0] div_cnt;
    logic          one_sec;

    // Single-cycle pulse once every CLK_FREQ cycles while running
    assign one_sec = start_stop && (div_cnt == DIV_MAX[CW-1:0]);

    // Clock divider: holds its count (including partial progress) while paused
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            div_cnt <= '0;
        end else if (start_stop) begin
            if (div_cnt == DIV_MAX[CW-1:0])
                div_cnt <= '0;
            else
                div_cnt <= div_cnt + 1'b1;
        end
    end

    // Stopwatch counters
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            seconds <= 6'd0;
            minutes <= 6'd0;
            hour    <= 1'b0;
        end else if (one_sec && !hour) begin
            if (seconds == 6'd59) begin
                seconds <= 6'd0;
                if (minutes == 6'd59) begin
                    minutes <= 6'd0;
                    hour    <= 1'b1;
                end else begin
                    minutes <= minutes + 6'd1;
                end
            end else begin
                seconds <= seconds + 6'd1;
            end
        end
    end

endmodule
