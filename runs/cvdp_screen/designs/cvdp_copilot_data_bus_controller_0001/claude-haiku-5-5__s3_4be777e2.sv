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

  // Arbitration state for first-come-first-served ordering across cycles.
  // When a master was granted but the slave did not accept (s_read low),
  // that master keeps priority on the next cycle.
  logic first_valid;   // a master is pending from a previous cycle
  logic first_sel;     // 0: m0 pending, 1: m1 pending

  logic gnt0;
  logic gnt1;

  // Combinational grant selection
  always_comb begin
    if (m0_valid && m1_valid) begin
      if (first_valid) begin
        gnt0 = ~first_sel;
        gnt1 =  first_sel;
      end else begin
        gnt0 = (AFINITY == 0);
        gnt1 = (AFINITY != 0);
      end
    end else begin
      gnt0 = m0_valid;
      gnt1 = m1_valid;
    end
  end

  // Slave ready is propagated to the granted master only
  assign m0_read = s_read & gnt0;
  assign m1_read = s_read & gnt1;

  // Registered output stage (latency = 1 cycle)
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s_valid     <= 1'b0;
      s_data      <= 32'd0;
      first_valid <= 1'b0;
      first_sel   <= 1'b0;
    end else begin
      if (s_read) begin
        // Slave accepts whatever is presented; output register is free
        s_valid <= (gnt0 & m0_valid) | (gnt1 & m1_valid);
        s_data  <= gnt1 ? m1_data : m0_data;
      end

      // Track a granted master that was not accepted so it keeps priority
      if ((gnt0 | gnt1) && !s_read) begin
        first_valid <= 1'b1;
        first_sel   <= gnt1;
      end else begin
        first_valid <= 1'b0;
      end
    end
  end

endmodule
