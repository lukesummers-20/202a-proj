module data_bus_controller #(
  parameter AFINITY = 0
  )(
  input         clk      ,
  input         rst_n    ,

  output        m0_read  ,
  input         m0_valid ,
  input [31:0]  m0_data  ,

  output        m1_read  ,
  input         m1_valid ,
  input [31:0]  m1_data  ,

  input         s_read   ,
  output        s_valid  ,
  output [31:0] s_data
);

  // ------------------------------------------------------------------
  // Arbitration
  //  - If a master was granted, stalled (valid & !s_read), the grant is
  //    locked to that master until its transfer completes (first come,
  //    first served for transactions presented at different cycles).
  //  - If both masters are valid in the same cycle, AFINITY selects the
  //    winner (0 -> m0, 1 -> m1).
  //  - If only one master is valid, that master is selected.
  // ------------------------------------------------------------------
  logic lock_r;
  logic lock_sel_r;
  logic sel;
  logic grant_valid;
  logic accept;

  always_comb begin
    if (lock_r)
      sel = lock_sel_r;
    else if (m0_valid && m1_valid)
      sel = (AFINITY != 0);
    else
      sel = m1_valid;

    grant_valid = sel ? m1_valid : m0_valid;
  end

  // Slave ready is transferred to the selected master's ready.
  assign m0_read = s_read & ~sel;
  assign m1_read = s_read &  sel;

  assign accept = grant_valid & s_read;

  // Lock management
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      lock_r     <= 1'b0;
      lock_sel_r <= 1'b0;
    end
    else begin
      if (grant_valid && !s_read) begin
        lock_r     <= 1'b1;
        lock_sel_r <= sel;
      end
      else begin
        lock_r     <= 1'b0;
        lock_sel_r <= 1'b0;
      end
    end
  end

  // ------------------------------------------------------------------
  // Output register stage (one-cycle latency)
  // ------------------------------------------------------------------
  logic        out_v_r;
  logic [31:0] out_d_r;
  wire  [31:0] sel_data = sel ? m1_data : m0_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      out_v_r <= 1'b0;
      out_d_r <= 32'd0;
    end
    else if (s_read) begin
      // Slave consumes the current output (if valid) and a new
      // transaction is loaded when accepted.
      out_v_r <= accept;
      if (accept)
        out_d_r <= sel_data;
    end
    // else: slave not ready, hold the current output
  end

  assign s_valid = out_v_r;
  assign s_data  = out_d_r;

endmodule
