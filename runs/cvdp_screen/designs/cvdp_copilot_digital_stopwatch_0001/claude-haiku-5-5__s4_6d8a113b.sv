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

    localparam int DIV_MAX = CLK_FREQ - 1;

    logic [$clog2(CLK_FREQ+1)-1:0] div_cnt;
    logic running;
    logic tick;

    // Stopwatch runs only when enabled and the 1-hour limit has not been reached
    assign running = start_stop & ~hour;

    // One-cycle pulse once every CLK_FREQ input clock cycles while running
    assign tick = running & (div_cnt == DIV_MAX);

    // Clock divider: holds its value while paused
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            div_cnt <= '0;
        end else if (running) begin
            if (div_cnt == DIV_MAX)
                div_cnt <= '0;
            else
                div_cnt <= div_cnt + 1'b1;
        end
    end

    // Seconds / minutes / hour counters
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
