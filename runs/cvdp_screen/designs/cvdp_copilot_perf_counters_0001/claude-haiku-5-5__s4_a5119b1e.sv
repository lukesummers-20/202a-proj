// File: rtl/cvdp_copilot_perf_counters.sv
// Performance counter with software-controlled read and clear.
//
// Behavior:
//  - count_q increments on every cycle where cpu_trig_i is high.
//  - p_count_o presents count_q only while sw_req_i is high; otherwise it is zero.
//  - A software read (sw_req_i high) schedules a clear. The counter is cleared
//    on the clock edge following the read. An increment arriving in that same
//    cycle is preserved, so the counter restarts at 1 rather than losing the event.
//  - Counter wraps naturally on overflow at CNT_W bits.
//  - All state uses positive-edge flip-flops with an asynchronous, active-high reset.

module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 32
) (
    input  logic             clk,
    input  logic             reset,      // asynchronous, active-high
    input  logic             sw_req_i,   // software read request
    input  logic             cpu_trig_i, // CPU pipeline event trigger
    output logic [CNT_W-1:0] p_count_o   // performance counter output
);

    logic [CNT_W-1:0] count_q;
    logic             sw_clr_q;  // registered software read, causes clear next cycle

    // Registered read-clear request: a read at cycle t clears the counter at t+1
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            sw_clr_q <= 1'b0;
        end else begin
            sw_clr_q <= sw_req_i;
        end
    end

    // Counter: increments on CPU trigger, cleared on the cycle after a software read
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            count_q <= '0;
        end else if (sw_clr_q) begin
            // Clear on the cycle after the read. Keep an event that coincides
            // with the clear so it is not lost.
            count_q <= cpu_trig_i ? {{(CNT_W-1){1'b0}}, 1'b1} : '0;
        end else if (cpu_trig_i) begin
            count_q <= count_q + 1'b1; // wraps on overflow
        end
    end

    // Output is visible only during a software read; zero otherwise
    assign p_count_o = sw_req_i ? count_q : '0;

endmodule
