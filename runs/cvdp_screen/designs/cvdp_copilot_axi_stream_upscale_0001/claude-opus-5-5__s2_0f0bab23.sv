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
  output logic [31:0] m_axis_data,
  input  logic        m_axis_ready
);

  logic        msb_out;
  logic [7:0]  ext_bits;
  logic [31:0] data_out;

  // MSB handling: optionally invert slave MSB
  assign msb_out  = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
  // Sign extension: replicate (possibly inverted) MSB or fill with zeros
  assign ext_bits = dfmt_se ? {8{msb_out}} : 8'h00;

  always_comb begin
    if (dfmt_enable)
      data_out = {ext_bits, msb_out, s_axis_data[22:0]};
    else
      data_out = {8'h00, s_axis_data};
  end

  assign s_axis_ready = m_axis_ready;

  always_ff @(posedge clk) begin
    if (!resetn) begin
      m_axis_valid <= 1'b0;
      m_axis_data  <= 32'd0;
    end else begin
      m_axis_valid <= s_axis_valid;
      m_axis_data  <= data_out;
    end
  end

endmodule
