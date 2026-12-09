module cvdp_copilot_decode_firstbit #(
  parameter int InWidth_g = 32,
  parameter int InReg_g   = 1,
  parameter int OutReg_g  = 1,
  parameter int PlRegs_g  = 1
)(
  input  logic                          Clk,
  input  logic                          Rst,
  input  logic [InWidth_g-1:0]          In_Data,
  input  logic                          In_Valid,
  output logic [$clog2(InWidth_g)-1:0]  Out_FirstBit,
  output logic                          Out_Found,
  output logic                          Out_Valid
);

  localparam int BW      = $clog2(InWidth_g);   // index width
  localparam int NL      = BW;                  // number of reduction levels
  localparam int NPad    = 1 << BW;             // padded width (power of two)
  localparam int CH      = (NL + PlRegs_g) / (PlRegs_g + 1); // levels per stage

  // Pipeline register inserted after combining level k (k = 1..NL-1)
  function automatic bit is_bnd(int k);
    return (k > 0) && (k < NL) && ((k % CH) == 0);
  endfunction

  // ------------------------------------------------------------------
  // Input stage
  // ------------------------------------------------------------------
  logic [InWidth_g-1:0] d_q;
  logic                 v_q;

  generate
    if (InReg_g != 0) begin : g_inreg
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          d_q <= '0;
          v_q <= 1'b0;
        end else begin
          d_q <= In_Data;
          v_q <= In_Valid;
        end
      end
    end else begin : g_inbypass
      assign d_q = In_Data;
      assign v_q = In_Valid;
    end
  endgenerate

  // ------------------------------------------------------------------
  // Tree reduction (combinational levels) with pipeline registers
  //   cf[k] / ci[k] / cv[k] : values at level k (after optional register)
  //   nf[k] / ni[k] / nv[k] : combinational result of level k
  //   rf[k] / ri[k] / rv[k] : pipeline registers at boundary level k
  // ------------------------------------------------------------------
  logic [NL:0][NPad-1:0]          cf, nf, rf;
  logic [NL:0][NPad-1:0][BW-1:0]  ci, ni, ri;
  logic [NL:0]                    cv, nv, rv;

  always_comb begin
    cf[0] = '0;
    cf[0][InWidth_g-1:0] = d_q;
    ci[0] = '0;
    cv[0] = v_q;
    nf[0] = cf[0];
    ni[0] = '0;
    nv[0] = v_q;

    for (int k = 1; k <= NL; k++) begin
      nf[k] = '0;
      ni[k] = '0;
      for (int j = 0; j < (NPad >> k); j++) begin
        nf[k][j] = cf[k-1][2*j] | cf[k-1][2*j+1];
        ni[k][j] = cf[k-1][2*j] ? ci[k-1][2*j] :
                   (ci[k-1][2*j+1] | BW'(1 << (k-1)));
      end
      nv[k] = cv[k-1];

      if (is_bnd(k)) begin
        cf[k] = rf[k];
        ci[k] = ri[k];
        cv[k] = rv[k];
      end else begin
        cf[k] = nf[k];
        ci[k] = ni[k];
        cv[k] = nv[k];
      end
    end
  end

  always_ff @(posedge Clk or posedge Rst) begin
    if (Rst) begin
      rf <= '0;
      ri <= '0;
      rv <= '0;
    end else begin
      for (int k = 1; k <= NL; k++) begin
        if (is_bnd(k)) begin
          rf[k] <= nf[k];
          ri[k] <= ni[k];
          rv[k] <= nv[k];
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // Final result
  // ------------------------------------------------------------------
  logic                 fnd_n;
  logic [BW-1:0]        idx_n;
  logic                 vld_n;

  assign fnd_n = cf[NL][0];
  assign idx_n = fnd_n ? ci[NL][0] : '0;
  assign vld_n = cv[NL];

  // ------------------------------------------------------------------
  // Output stage
  // ------------------------------------------------------------------
  generate
    if (OutReg_g != 0) begin : g_outreg
      always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
          Out_FirstBit <= '0;
          Out_Found    <= 1'b0;
          Out_Valid    <= 1'b0;
        end else begin
          Out_FirstBit <= idx_n;
          Out_Found    <= fnd_n;
          Out_Valid    <= vld_n;
        end
      end
    end else begin : g_outbypass
      assign Out_FirstBit = idx_n;
      assign Out_Found    = fnd_n;
      assign Out_Valid    = vld_n;
    end
  endgenerate

endmodule
