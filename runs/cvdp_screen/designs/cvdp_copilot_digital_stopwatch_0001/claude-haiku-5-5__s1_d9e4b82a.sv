module dig_stopwatch #(
    parameter int CLK_FREQ = 50_000_000
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       start_stop,
    output logic [5:0] seconds,
    output logic [5:0] minutes,
    output logic       hour
);

    // Width of the clock-cycle divider (at least 1 bit)
    localparam int CNT_W = (CLK_FREQ > 1) ? $clog2(CLK_FREQ) : 1;
    localparam logic [CNT_W-1:0] CNT_MAX = CNT_W'(CLK_FREQ - 1);

    logic [CNT_W-1:0] div_cnt;
    logic             run_en;
    logic             tick;

    // Counting is enabled only while started and before the 1-hour limit is reached
    assign run_en = start_stop && !hour;

    // One-clock-cycle pulse once per second
    assign tick = run_en && (div_cnt == CNT_MAX);

    // Clock divider: holds its value when paused (preserves partial progress)
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            div_cnt <= '0;
        end else if (run_en) begin
            if (div_cnt == CNT_MAX)
                div_cnt <= '0;
            else
                div_cnt <= div_cnt + 1'b1;
        end
    end

    // Seconds / minutes / hour counters, updated on the one-second pulse
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            seconds <= '0;
            minutes <= '0;
            hour    <= 1'b0;
        end else if (tick) begin
            if (seconds == 6'd59) begin
                seconds <= '0;
                if (minutes == 6'd59) begin
                    minutes <= '0;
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
