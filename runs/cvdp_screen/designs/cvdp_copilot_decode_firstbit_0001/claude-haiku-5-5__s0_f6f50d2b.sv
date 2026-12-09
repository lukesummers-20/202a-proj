module cvdp_copilot_decode_firstbit #(
  parameter int InWidth_g = 32,
  parameter bit InReg_g   = 1'b1,
  parameter bit OutReg_g  = 1'b1,
  parameter int PlRegs_g  = 1
)(
  input  logic                                                  Clk,
  input  logic                                                  Rst,
  input  logic [InWidth_g-1:0]                                  In_Data,
  input  logic                                                  In_Valid,
  output logic [((InWidth_g < 2) ? 1 : $clog2(InWidth_g))-1:0]  Out_FirstBit,
  output logic                                                  Out_Found,
  output logic                                                  Out_Valid
);

  // ------------------------------------------------------------------
  // Derived parameters
  // ------------------------------------------------------------------
  localparam int LogN = (InWidth_g < 2) ? 1 : $clog2(InWidth_g); // index width
  localparam int N    = 1 << LogN;                                // padded width
  localparam int S    = PlRegs_g + 1;                             // number of stages
  localparam int LPS  = (LogN + S - 1) / S;                       // tree levels per stage

  // ------------------------------------------------------------------
  // Input stage
  // ------------------------------------------------------------------
  logic [InWidth_g-1:0] in_d_s;
  logic                 in_v_s;

  generate
    if (InReg_g) begin : g_inreg
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          in_d_s <= '0;
          in_v_s <= 1'b0;
        end else begin
          in_d_s <= In_Data;
          in_v_s <= In_Valid;
        end
      end
    end else begin : g_inbyp
      assign in_d_s = In_Data;
      assign in_v_s = In_Valid;
    end
  endgenerate

  // ------------------------------------------------------------------
  // Leaf preparation: pad to power of two, index = bit position
  // ------------------------------------------------------------------
  logic [N-1:0]                leaf_f;
  logic [N-1:0][LogN-1:0]      leaf_ix;

  always_comb begin
    for (int i = 0; i < N; i++) begin
      leaf_f[i]  = (i < InWidth_g) ? in_d_s[i] : 1'b0;
      leaf_ix[i] = LogN'(i);
    end
  end

  // ------------------------------------------------------------------
  // Pipelined priority tree
  // Each node: found = lo_found | hi_found ; idx = lo_found ? lo_idx : hi_idx
  // In-place reduction is safe because position j is written only after
  // positions 2j and 2j+1 have been consumed.
  // ------------------------------------------------------------------
  generate
    for (genvar k = 0; k < S; k++) begin : g_stage
      localparam int LO = k * LPS;
      localparam int HI = ((LO + LPS) > LogN) ? LogN : (LO + LPS);

      logic [N-1:0]           f_in;
      logic [N-1:0]           f_c;
      logic [N-1:0]           f_q;
      logic [N-1:0][LogN-1:0] ix_in;
      logic [N-1:0][LogN-1:0] ix_c;
      logic [N-1:0][LogN-1:0] ix_q;
      logic                   v_in;
      logic                   v_q;

      if (k == 0) begin : g_src
        assign f_in  = leaf_f;
        assign ix_in = leaf_ix;
        assign v_in  = in_v_s;
      end else begin : g_src
        assign f_in  = g_stage[k-1].f_q;
        assign ix_in = g_stage[k-1].ix_q;
        assign v_in  = g_stage[k-1].v_q;
      end

      always_comb begin
        f_c  = f_in;
        ix_c = ix_in;
        for (int l = LO; l < HI; l++) begin
          for (int j = 0; j < (N >> (l + 1)); j++) begin
            if (f_c[2*j])
              ix_c[j] = ix_c[2*j];
            else
              ix_c[j] = ix_c[2*j+1];
            f_c[j] = f_c[2*j] | f_c[2*j+1];
          end
        end
      end

      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          f_q  <= '0;
          ix_q <= '0;
          v_q  <= 1'b0;
        end else begin
          f_q  <= f_c;
          ix_q <= ix_c;
          v_q  <= v_in;
        end
      end
    end
  endgenerate

  // ------------------------------------------------------------------
  // Result from last pipeline stage (root node at position 0)
  // ------------------------------------------------------------------
  logic            found_c;
  logic [LogN-1:0] idx_c;
  logic            valid_c;
  logic [LogN-1:0] fb_d;

  assign found_c = g_stage[S-1].f_q[0];
  assign idx_c   = g_stage[S-1].ix_q[0];
  assign valid_c = g_stage[S-1].v_q;
  assign fb_d    = found_c ? idx_c : '0;

  // ------------------------------------------------------------------
  // Output stage
  // ------------------------------------------------------------------
  generate
    if (OutReg_g) begin : g_outreg
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          Out_FirstBit <= '0;
          Out_Found    <= 1'b0;
          Out_Valid    <= 1'b0;
        end else begin
          Out_FirstBit <= fb_d;
          Out_Found    <= found_c;
          Out_Valid    <= valid_c;
        end
      end
    end else begin : g_outbyp
      assign Out_FirstBit = fb_d;
      assign Out_Found    = found_c;
      assign Out_Valid    = valid_c;
    end
  endgenerate

endmodule
