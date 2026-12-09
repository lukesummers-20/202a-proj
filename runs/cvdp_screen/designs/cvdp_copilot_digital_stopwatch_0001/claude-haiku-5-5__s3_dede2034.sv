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

    // Width of the clock divider counter
    localparam int DIV_W = (CLK_FREQ > 1) ? $clog2(CLK_FREQ) : 1;

    logic [DIV_W-1:0] div_cnt;
    logic             tick;   // single input-clock-cycle pulse once per second
    logic             running;

    // Stopwatch runs only when started and not yet at one hour
    assign running = start_stop & ~hour;

    // Clock divider: counts CLK_FREQ cycles per one-second pulse.
    // Holds its count (partial progress) when paused.
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            div_cnt <= '0;
        end else if (running) begin
            if (div_cnt == DIV_W'(CLK_FREQ - 1))
                div_cnt <= '0;
            else
                div_cnt <= div_cnt + 1'b1;
        end
    end

    assign tick = running && (div_cnt == DIV_W'(CLK_FREQ - 1));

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
