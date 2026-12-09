module axis_upscale (
  input  wire        clk,
  input  wire        resetn,

  input  wire        dfmt_enable,
  input  wire        dfmt_type,
  input  wire        dfmt_se,

  input  wire        s_axis_valid,
  output wire        s_axis_ready,
  input  wire [23:0] s_axis_data,

  output reg         m_axis_valid,
  input  wire        m_axis_ready,
  output reg  [31:0] m_axis_data
);

  // MSB handling: optionally inverted (offset-binary <-> two's complement)
  wire        msb_s;
  wire        ext_s;
  wire [31:0] data_fmt_s;
  wire [31:0] data_out_s;

  assign msb_s      = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
  assign ext_s      = dfmt_se & msb_s;
  assign data_fmt_s = {{8{ext_s}}, msb_s, s_axis_data[22:0]};
  assign data_out_s = dfmt_enable ? data_fmt_s : {8'd0, s_axis_data};

  // Single pipeline stage, ready passes straight through
  assign s_axis_ready = m_axis_ready;

  always @(posedge clk) begin
    if (!resetn) begin
      m_axis_valid <= 1'b0;
      m_axis_data  <= 32'd0;
    end else if (m_axis_ready) begin
      m_axis_valid <= s_axis_valid;
      m_axis_data  <= data_out_s;
    end
  end

endmodule
