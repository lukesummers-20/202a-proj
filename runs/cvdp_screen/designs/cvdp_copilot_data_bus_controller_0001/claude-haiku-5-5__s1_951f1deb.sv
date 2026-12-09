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
  // Output (slave-facing) pipeline register: gives one cycle latency
  // ------------------------------------------------------------------
  logic        s_valid_q;
  logic [31:0] s_data_q;

  // Pending flags: master was presenting valid in the previous cycle
  // and was not accepted (used for first-come, first-served ordering)
  logic        pend0_q;
  logic        pend1_q;

  // Slot can accept a new transaction when it is empty or being drained
  logic        slot_free;

  logic        win0;
  logic        win1;

  assign slot_free = ~s_valid_q | s_read;

  // ------------------------------------------------------------------
  // Arbitration
  //  - Only one master valid      : that master wins
  //  - Both valid, one was waiting : the waiting master wins (FCFS)
  //  - Both valid, same arrival    : AFINITY decides
  // ------------------------------------------------------------------
  always_comb begin
    win0 = 1'b0;
    win1 = 1'b0;
    if (m0_valid && !m1_valid) begin
      win0 = 1'b1;
    end
    else if (!m0_valid && m1_valid) begin
      win1 = 1'b1;
    end
    else if (m0_valid && m1_valid) begin
      if (pend0_q && !pend1_q) begin
        win0 = 1'b1;
      end
      else if (pend1_q && !pend0_q) begin
        win1 = 1'b1;
      end
      else begin
        if (AFINITY == 0) win0 = 1'b1;
        else              win1 = 1'b1;
      end
    end
  end

  // Master ready: slave ready propagated through the slot, only to winner
  assign m0_read = slot_free & win0;
  assign m1_read = slot_free & win1;

  // ------------------------------------------------------------------
  // Sequential logic
  // ------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s_valid_q <= 1'b0;
      s_data_q  <= 32'd0;
      pend0_q   <= 1'b0;
      pend1_q   <= 1'b0;
    end
    else begin
      if (slot_free) begin
        s_valid_q <= win0 | win1;
        if (win0)
          s_data_q <= m0_data;
        else if (win1)
          s_data_q <= m1_data;
      end

      pend0_q <= m0_valid & ~m0_read;
      pend1_q <= m1_valid & ~m1_read;
    end
  end

  // ------------------------------------------------------------------
  // Slave outputs
  // ------------------------------------------------------------------
  assign s_valid = s_valid_q;
  assign s_data  = s_data_q;

endmodule
