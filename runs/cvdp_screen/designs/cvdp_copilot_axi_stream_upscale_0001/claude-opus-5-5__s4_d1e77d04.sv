module axis_upscale (
  input  logic        clk,
  input  logic        resetn,

  input  logic        dfmt_enable,
  input  logic        dfmt_type,
  input  logic        dfmt_se,

  input  logic        s_axis_valid,
  output logic        s_axis_ready,
  input  logic [23:0] s_axis_data,

  output logic        m_axis_valid,
  input  logic        m_axis_ready,
  output logic [31:0] m_axis_data
);

  logic        msb;
  logic [7:0]  ext;
  logic [31:0] data_fmt;

  assign s_axis_ready = m_axis_ready;

  always_comb begin
    msb = s_axis_data[23] ^ dfmt_type;
    ext = dfmt_se ? {8{msb}} : 8'b0;
    if (dfmt_enable)
      data_fmt = {ext, msb, s_axis_data[22:0]};
    else
      data_fmt = {8'b0, s_axis_data};
  end

  always_ff @(posedge clk) begin
    if (!resetn) begin
      m_axis_valid <= 1'b0;
      m_axis_data  <= 32'b0;
    end else if (m_axis_ready) begin
      m_axis_valid <= s_axis_valid;
      m_axis_data  <= data_fmt;
    end
  end

endmodule
