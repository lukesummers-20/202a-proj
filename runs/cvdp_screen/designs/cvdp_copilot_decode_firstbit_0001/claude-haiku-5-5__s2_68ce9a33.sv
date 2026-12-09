module cvdp_copilot_decode_firstbit #(
  parameter int InWidth_g = 32,
  parameter bit InReg_g   = 1'b1,
  parameter bit OutReg_g  = 1'b1,
  parameter int PlRegs_g  = 1
)(
  input  logic                        Clk,
  input  logic                        Rst,
  input  logic [InWidth_g-1:0]        In_Data,
  input  logic                        In_Valid,
  output logic [$clog2(InWidth_g)-1:0] Out_FirstBit,
  output logic                        Out_Found,
  output logic                        Out_Valid
);

  // Internal parameters
  localparam int B   = $clog2(InWidth_g);   // index width
  localparam int N   = 1 << B;              // padded width (power of two)
  localparam int LPS = (B + PlRegs_g) / (PlRegs_g + 1); // tree levels per segment

  typedef struct packed {
    logic [N-1:0]         f;   // found flags per tree node
    logic [N-1:0][B-1:0]  i;   // index per tree node
  } st_t;

  // Reduce a range of tree levels [seg_lo, seg_hi) of the priority tree
  function automatic st_t reduce_seg(input st_t s_in, input int seg_lo, input int seg_hi);
    st_t s;
    int  cnt;
    logic [B-1:0] bm;
    logic         lf, rf;
    logic [B-1:0] li, ri;
    begin
      s = s_in;
      for (int l = 0; l < B; l++) begin
        if ((l >= seg_lo) && (l < seg_hi)) begin
          cnt = N >> l;
          bm  = '0;
          bm[l] = 1'b1;
          for (int j = 0; j < (cnt / 2); j++) begin
            lf = s.f[2*j];
            rf = s.f[2*j+1];
            li = s.i[2*j];
            ri = s.i[2*j+1];
            s.f[j] = lf | rf;
            s.i[j] = lf ? li : (ri | bm);
          end
        end
      end
      reduce_seg = s;
    end
  endfunction

  // Input stage
  logic [InWidth_g-1:0] din_s;
  logic                 din_v_s;

  generate
    if (InReg_g) begin : g_in_reg
      logic [InWidth_g-1:0] d_q;
      logic                 v_q;
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          d_q <= '0;
          v_q <= 1'b0;
        end else begin
          d_q <= In_Data;
          v_q <= In_Valid;
        end
      end
      assign din_s   = d_q;
      assign din_v_s = v_q;
    end else begin : g_in_comb
      assign din_s   = In_Data;
      assign din_v_s = In_Valid;
    end
  endgenerate

  // Pad to power of two
  logic [N-1:0] d_pad;
  always_comb begin
    d_pad = '0;
    d_pad[InWidth_g-1:0] = din_s;
  end

  // Pipeline stage signals
  st_t                 stage_in  [0:PlRegs_g];
  st_t                 stage_out [0:PlRegs_g];
  logic                stage_v_in [0:PlRegs_g];

  st_t                 pipe_q [0:PlRegs_g];
  logic                pipe_v [0:PlRegs_g];

  always_comb begin
    st_t in_st;
    in_st.f = d_pad;
    in_st.i = '0;

    stage_in[0]   = in_st;
    stage_v_in[0] = din_v_s;
    for (int k = 1; k <= PlRegs_g; k++) begin
      stage_in[k]   = pipe_q[k-1];
      stage_v_in[k] = pipe_v[k-1];
    end

    for (int k = 0; k <= PlRegs_g; k++) begin
      stage_out[k] = reduce_seg(stage_in[k], k * LPS, (k + 1) * LPS);
    end
  end

  // Pipeline registers (PlRegs_g of them)
  always_ff @(posedge Clk or posedge Rst) begin
    if (Rst) begin
      for (int k = 0; k <= PlRegs_g; k++) begin
        pipe_q[k] <= '0;
        pipe_v[k] <= 1'b0;
      end
    end else begin
      for (int k = 0; k < PlRegs_g; k++) begin
        pipe_q[k] <= stage_out[k];
        pipe_v[k] <= stage_v_in[k];
      end
    end
  end

  // Final result
  logic                 fin_found;
  logic [B-1:0]         fin_idx;
  logic                 fin_v;
  st_t                  fin;

  always_comb begin
    fin       = stage_out[PlRegs_g];
    fin_found = fin.f[0];
    fin_idx   = fin_found ? fin.i[0] : '0;
    fin_v     = stage_v_in[PlRegs_g];
  end

  // Output stage
  generate
    if (OutReg_g) begin : g_out_reg
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          Out_FirstBit <= '0;
          Out_Found    <= 1'b0;
          Out_Valid    <= 1'b0;
        end else begin
          Out_FirstBit <= fin_idx;
          Out_Found    <= fin_found;
          Out_Valid    <= fin_v;
        end
      end
    end else begin : g_out_comb
      assign Out_FirstBit = fin_idx;
      assign Out_Found    = fin_found;
      assign Out_Valid    = fin_v;
    end
  endgenerate

endmodule
