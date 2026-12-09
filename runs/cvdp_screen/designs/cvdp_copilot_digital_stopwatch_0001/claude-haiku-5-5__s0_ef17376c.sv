module dig_stopwatch #(
    parameter int CLK_FREQ = 50000000
) (
    input  logic       clk,
    input  logic       reset,      // asynchronous, active-high
    input  logic       start_stop, // high = run, low = pause
    output logic [5:0] seconds,    // 0-59
    output logic [5:0] minutes,    // 0-59
    output logic       hour        // set to 1 after one hour elapses
);

    // Width of the clock-cycle divider and its terminal count
    localparam int CNT_W = (CLK_FREQ > 1) ? $clog2(CLK_FREQ) : 1;
    localparam logic [CNT_W-1:0] DIV_MAX = CNT_W'(CLK_FREQ - 1);

    logic [CNT_W-1:0] div_cnt;
    logic             tick;   // one-clk-cycle pulse once per second

    // One-second pulse: asserted for exactly one input clock period
    // when the divider reaches its terminal count while running.
    assign tick = start_stop && !hour && (div_cnt == DIV_MAX);

    // Clock divider: holds its count while paused (preserves partial progress)
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            div_cnt <= '0;
        end else if (start_stop && !hour) begin
            if (div_cnt == DIV_MAX)
                div_cnt <= '0;
            else
                div_cnt <= div_cnt + 1'b1;
        end
    end

    // Seconds / minutes / hour counters, updated on the one-second pulse
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            seconds <= 6'd0;
            minutes <= 6'd0;
            hour    <= 1'b0;
        end else if (tick) begin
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
