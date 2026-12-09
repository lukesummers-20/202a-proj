module cvdp_copilot_perf_counters #(
    parameter CNT_W = 4                    // counter width in bits
) (
    input  wire             clk,          // clock
    input  wire             reset,        // active-high asynchronous reset
    input  wire             sw_req_i,     // software read request
    input  wire             cpu_trig_i,   // event to count
    output wire [CNT_W-1:0] p_count_o     // event count while sw_req_i is 1, otherwise 0 (combinational)
);
