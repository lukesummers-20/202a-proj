module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 4
) (
    input  logic             clk,
    input  logic             reset,
    input  logic             sw_req_i,
    input  logic             cpu_trig_i,
    output logic [CNT_W-1:0] p_count_o
);

    logic [CNT_W-1:0] count_q;
    logic [CNT_W-1:0] count_d;
    logic [CNT_W-1:0] trig_inc;

    // Zero-extended increment value (1 when a CPU trigger event occurs)
    assign trig_inc = {{(CNT_W-1){1'b0}}, cpu_trig_i};

    // Next-state logic:
    //  - On a software read, the counter restarts from zero; any trigger
    //    occurring in the same cycle is still captured (count restarts at 1).
    //  - Otherwise, increment on a trigger (wraps naturally on overflow).
    always_comb begin
        if (sw_req_i)
            count_d = trig_inc;
        else
            count_d = count_q + trig_inc;
    end

    // Counter register: positive-edge clocked, asynchronous active-high reset
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            count_q <= '0;
        else
            count_q <= count_d;
    end

    // Output is only visible during a software read request
    assign p_count_o = sw_req_i ? count_q : '0;

endmodule
