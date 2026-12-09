module axis_upscale (
  input  wire        clk,
  input  wire        resetn,

  input  wire        dfmt_enable,
  input  wire        dfmt_type,
  input  wire        dfmt_se,

  input  wire        s_axis_valid,
  input  wire [23:0] s_axis_data,
  output wire        s_axis_ready,

  output reg         m_axis_valid,
  output reg  [31:0] m_axis_data,
  input  wire        m_axis_ready
);

  // Effective data-format controls (only active when dfmt_enable is set)
  wire        type_s    = dfmt_enable & dfmt_type;
  wire        signext_s = dfmt_enable & dfmt_se;

  // MSB optionally inverted (offset-binary <-> two's complement)
  wire [23:0] m_data_s  = {s_axis_data[23] ^ type_s, s_axis_data[22:0]};

  // Upper bits: sign-extend or zero-fill
  wire [7:0]  sign_s    = signext_s ? {8{m_data_s[23]}} : 8'h00;

  wire [31:0] data_out_s = {sign_s, m_data_s};

  // Ready passes straight through
  assign s_axis_ready = m_axis_ready;

  // Single pipeline register stage
  always @(posedge clk) begin
    if (resetn == 1'b0) begin
      m_axis_valid <= 1'b0;
      m_axis_data  <= 32'h0;
    end else begin
      m_axis_valid <= s_axis_valid;
      m_axis_data  <= data_out_s;
    end
  end

endmodule
