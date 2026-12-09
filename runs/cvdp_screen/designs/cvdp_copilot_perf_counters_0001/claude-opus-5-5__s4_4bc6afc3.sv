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

  // Next-state logic:
  // - On a software read, the counter restarts from zero (counting the
  //   current trigger, if any, so no event is lost).
  // - Otherwise, increment on each CPU trigger; overflow wraps naturally.
  always_comb begin
    if (sw_req_i)
      count_d = CNT_W'(cpu_trig_i);
    else
      count_d = count_q + CNT_W'(cpu_trig_i);
  end

  // Positive edge-triggered flops with asynchronous active-high reset
  always_ff @(posedge clk or posedge reset) begin
    if (reset)
      count_q <= '0;
    else
      count_q <= count_d;
  end

  // Output the counter only on a software read; otherwise drive zero
  assign p_count_o = sw_req_i ? count_q : '0;

endmodule
