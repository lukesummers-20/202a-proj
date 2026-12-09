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
  // ------------------------------------------------------------------
  // Waiter tracking: a master that was valid but could not be accepted
  // is remembered (wv/wsel) so that it keeps priority over a master that
  // arrives later (first come, first served). Simultaneous requests are
  // resolved by AFINITY.
  logic       wv;      // a waiting master is recorded
  logic       wsel;    // which master is waiting (0 = m0, 1 = m1)

  logic       v0, v1;
  logic       arb_sel;
  logic       arb_v;
  logic       cand_sel;
  logic       cand_v;
  logic       load;    // output stage can accept a new transaction
  logic       acc;     // transaction accepted this cycle
  logic       other_v;

  logic       s_valid_r;
  logic [31:0] s_data_r;

  assign v0 = m0_valid;
  assign v1 = m1_valid;

  // Arbitration among live requests (simultaneous -> AFINITY decides)
  always_comb begin
    if (v0 && v1) begin
      arb_sel = (AFINITY != 0) ? 1'b1 : 1'b0;
    end else begin
      arb_sel = v1;
    end
    arb_v = v0 | v1;
  end

  // Candidate selection: a recorded waiter has priority (FCFS)
  always_comb begin
    if (wv) begin
      cand_sel = wsel;
      cand_v   = wsel ? v1 : v0;
    end else begin
      cand_sel = arb_sel;
      cand_v   = arb_v;
    end
  end

  // Output stage can take a new transaction when empty or being drained
  assign load = !s_valid_r || s_read;
  assign acc  = cand_v && load;

  // Ready to masters is derived from slave ready (through load)
  assign m0_read = acc & ~cand_sel;
  assign m1_read = acc &  cand_sel;

  assign other_v = cand_sel ? v0 : v1;

  // ------------------------------------------------------------------
  // Sequential logic (one-cycle latency output stage)
  // ------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s_valid_r <= 1'b0;
      s_data_r  <= 32'd0;
      wv        <= 1'b0;
      wsel      <= 1'b0;
    end else begin
      // Output register
      if (acc) begin
        s_valid_r <= 1'b1;
        s_data_r  <= cand_sel ? m1_data : m0_data;
      end else if (s_read) begin
        s_valid_r <= 1'b0;
      end

      // Waiter bookkeeping
      if (acc) begin
        // Accepted master leaves the queue; the other valid master (if any)
        // becomes the next waiter.
        wv   <= other_v;
        wsel <= ~cand_sel;
      end else if (arb_v) begin
        if (!wv) begin
          wv   <= 1'b1;
          wsel <= arb_sel;
        end
      end else begin
        wv <= 1'b0;
      end
    end
  end

  assign s_valid = s_valid_r;
  assign s_data  = s_data_r;

endmodule
