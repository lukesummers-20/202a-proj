module cvdp_copilot_perf_counters #(
    parameter CNT_W = 4                    // counter width in bits
) (
    input  logic             clk,          // clock
    input  logic             reset,        // active-high asynchronous reset
    input  logic             sw_req_i,     // software read request
    input  logic             cpu_trig_i,   // event to count
    output logic [CNT_W-1:0] p_count_o     // event count while sw_req_i is 1, otherwise 0 (combinational)
);
