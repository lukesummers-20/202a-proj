// File: rtl/cvdp_copilot_perf_counters.sv
// Performance counter with software-controlled read/clear.
//
// - Increments on each cycle where cpu_trig_i is high.
// - p_count_o shows the current count only while sw_req_i is high; otherwise it is zero.
// - A software read clears the counter at the clock edge that ends the read cycle,
//   so the counter reads zero in the following cycle.
// - A trigger occurring in the same cycle as a read is not lost: it is counted
//   as the first event of the new window.
// - Overflow wraps modulo 2**CNT_W.
// - Positive-edge flip-flops with asynchronous active-high reset.

module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 32
) (
    input  logic             clk,
    input  logic             reset,
    input  logic             sw_req_i,
    input  logic             cpu_trig_i,
    output logic [CNT_W-1:0] p_count_o
);

    logic [CNT_W-1:0] count_q;

    // Counter update: asynchronous reset, read-triggered clear, trigger increment.
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            count_q <= '0;
        end else if (sw_req_i) begin
            // Software read: value has been presented this cycle; clear for next cycle.
            // A trigger in this same cycle is counted into the new window.
            count_q <= {{(CNT_W-1){1'b0}}, cpu_trig_i};
        end else if (cpu_trig_i) begin
            count_q <= count_q + 1'b1;  // modulo 2**CNT_W wrap-around
        end
    end

    // Output is only driven when a software read is requested; otherwise zero.
    assign p_count_o = sw_req_i ? count_q : {CNT_W{1'b0}};

endmodule
