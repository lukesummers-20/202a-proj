// File: rtl/cvdp_copilot_perf_counters.sv
// Description: Parameterizable performance counter with software-controlled read/clear.
//  - cnt_q increments on each cycle where cpu_trig_i is high (wraps on overflow).
//  - p_count_o presents cnt_q only while sw_req_i is high; otherwise it is zero.
//  - A software read (sw_req_i high) clears the counter at the end of that read cycle,
//    so the counter is zero in the following cycle. A trigger coincident with a read
//    is preserved as a count of 1 in the cleared counter.
//  - Positive-edge flip-flops with asynchronous, active-high reset.

module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 32
) (
    input  logic             clk,
    input  logic             reset,
    input  logic             sw_req_i,
    input  logic             cpu_trig_i,
    output logic [CNT_W-1:0] p_count_o
);

    logic [CNT_W-1:0] cnt_q;

    // Counter: asynchronous reset, clear on software read, otherwise increment on trigger.
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            cnt_q <= '0;
        end else if (sw_req_i) begin
            // Read consumed: counter restarts from zero in the next cycle.
            // A trigger in the same cycle is retained as one event.
            cnt_q <= {{(CNT_W-1){1'b0}}, cpu_trig_i};
        end else if (cpu_trig_i) begin
            // Modulo arithmetic: overflow wraps according to CNT_W.
            cnt_q <= cnt_q + 1'b1;
        end
    end

    // Output: value is visible only during a software read; zero otherwise.
    assign p_count_o = sw_req_i ? cnt_q : {CNT_W{1'b0}};

endmodule
