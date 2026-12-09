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

  // Arbitration / pipeline control
  logic        sel;          // 0 -> m0 selected, 1 -> m1 selected
  logic        cand_valid;   // selected master presents a valid transaction
  logic        accept;       // output stage can take a new transaction
  logic        hs;           // transfer from selected master into output stage
  logic [31:0] sel_data;

  // FCFS tracking: a master that was presented but not accepted keeps priority
  logic        wait_q;
  logic        wsel_q;

  // Output register stage (one-cycle latency)
  logic        valid_q;
  logic [31:0] data_q;

  always_comb begin
    // Select master
    if (wait_q)
      sel = wsel_q;                       // first come, first served
    else if (m0_valid && m1_valid)
      sel = (AFINITY != 0);               // simultaneous request: AFINITY decides
    else
      sel = m1_valid;                     // only one (or no) master requesting

    cand_valid = sel ? m1_valid : m0_valid;
    sel_data   = sel ? m1_data  : m0_data;

    // Ready is passed through from slave ready (output stage free or being drained)
    accept = ~valid_q | s_read;
    hs     = cand_valid & accept;
  end

  // Master ready: only the selected master is ready, and only when accepted
  assign m0_read = accept & m0_valid & ~sel;
  assign m1_read = accept & m1_valid &  sel;

  // Slave interface
  assign s_valid = valid_q;
  assign s_data  = data_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= 1'b0;
      data_q  <= 32'd0;
      wait_q  <= 1'b0;
      wsel_q  <= 1'b0;
    end
    else begin
      // Output stage update
      if (accept) begin
        valid_q <= hs;
        if (hs)
          data_q <= sel_data;
      end

      // FCFS bookkeeping
      if (hs) begin
        wait_q <= 1'b0;
      end
      else if (cand_valid) begin
        wait_q <= 1'b1;
        wsel_q <= sel;
      end
    end
  end

endmodule
