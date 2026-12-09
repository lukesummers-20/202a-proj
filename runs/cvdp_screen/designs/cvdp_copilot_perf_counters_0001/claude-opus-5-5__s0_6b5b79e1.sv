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
  logic [CNT_W-1:0] trig_ext;

  // Zero-extend the trigger to counter width
  assign trig_ext = {{(CNT_W-1){1'b0}}, cpu_trig_i};

  // Next-state logic:
  //  - On a software read, the counter restarts from zero (but still
  //    captures a trigger that happens in the same cycle).
  //  - Otherwise, it increments on each trigger, wrapping naturally on overflow.
  always_comb begin
    if (sw_req_i)
      count_d = trig_ext;
    else
      count_d = count_q + trig_ext;
  end

  // Counter register: positive-edge clock, asynchronous active-high reset
  always_ff @(posedge clk or posedge reset) begin
    if (reset)
      count_q <= '0;
    else
      count_q <= count_d;
  end

  // Output the counter value only during a software read
  assign p_count_o = sw_req_i ? count_q : '0;

endmodule
