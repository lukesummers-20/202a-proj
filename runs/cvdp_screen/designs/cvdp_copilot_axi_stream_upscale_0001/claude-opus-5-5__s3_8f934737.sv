module axis_upscale (
  input  logic        clk,
  input  logic        resetn,

  input  logic        dfmt_enable,
  input  logic        dfmt_type,
  input  logic        dfmt_se,

  input  logic        s_axis_valid,
  input  logic [23:0] s_axis_data,
  output logic        s_axis_ready,

  output logic        m_axis_valid,
  input  logic        m_axis_ready,
  output logic [31:0] m_axis_data
);

  logic        sign_s;
  logic [31:0] data_out_s;

  // MSB carried forward, optionally inverted (offset binary <-> two's complement)
  assign sign_s = dfmt_type ^ s_axis_data[23];

  always_comb begin
    if (dfmt_enable)
      data_out_s = {{8{dfmt_se & sign_s}}, sign_s, s_axis_data[22:0]};
    else
      data_out_s = {8'b0, s_axis_data};
  end

  // Single pipeline register stage
  always_ff @(posedge clk) begin
    if (!resetn) begin
      m_axis_valid <= 1'b0;
      s_axis_ready <= 1'b0;
      m_axis_data  <= 32'b0;
    end else begin
      m_axis_valid <= s_axis_valid;
      s_axis_ready <= m_axis_ready;
      m_axis_data  <= data_out_s;
    end
  end

endmodule
