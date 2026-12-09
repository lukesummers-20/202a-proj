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
  // - On a software read, the counter restarts from zero (but still
  //   captures a trigger arriving in the same cycle so no event is lost).
  // - Otherwise, increment on each CPU trigger; wraps naturally on overflow.
  always_comb begin
    if (sw_req_i)
      count_d = {{(CNT_W-1){1'b0}}, cpu_trig_i};
    else
      count_d = count_q + {{(CNT_W-1){1'b0}}, cpu_trig_i};
  end

  // Counter register: positive-edge clock, asynchronous active-high reset
  always_ff @(posedge clk or posedge reset) begin
    if (reset)
      count_q <= '0;
    else
      count_q <= count_d;
  end

  // Output only visible during a software read request
  assign p_count_o = sw_req_i ? count_q : '0;

endmodule
