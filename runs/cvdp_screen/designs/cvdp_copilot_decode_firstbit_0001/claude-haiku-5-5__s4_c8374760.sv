module cvdp_copilot_decode_firstbit #(
    parameter int InWidth_g = 32,
    parameter bit InReg_g   = 1'b1,
    parameter bit OutReg_g  = 1'b1,
    parameter int PlRegs_g  = 1
) (
    input  logic                          Clk,
    input  logic                          Rst,
    input  logic [InWidth_g-1:0]          In_Data,
    input  logic                          In_Valid,
    output logic [$clog2(InWidth_g)-1:0]  Out_FirstBit,
    output logic                          Out_Found,
    output logic                          Out_Valid
);

    localparam int BinBits_c = $clog2(InWidth_g);
    localparam int NN        = 1 << BinBits_c;          // padded width (power of two)
    localparam int LV        = BinBits_c;               // number of tree levels
    localparam int GRP       = (LV + PlRegs_g) / (PlRegs_g + 1); // levels per pipeline segment
    localparam int NB        = (LV > 0) ? ((LV - 1) / GRP) : 0;  // actual number of pipeline regs

    // ------------------------------------------------------------------
    // Input stage
    // ------------------------------------------------------------------
    logic [InWidth_g-1:0] in_data_s;
    logic                 in_valid_s;

    generate
        if (InReg_g) begin : g_inreg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    in_data_s  <= '0;
                    in_valid_s <= 1'b0;
                end else begin
                    in_data_s  <= In_Data;
                    in_valid_s <= In_Valid;
                end
            end
        end else begin : g_inpass
            assign in_data_s  = In_Data;
            assign in_valid_s = In_Valid;
        end
    endgenerate

    // Pad to power of two
    logic [NN-1:0] d_pad;
    always_comb begin
        d_pad = '0;
        d_pad[InWidth_g-1:0] = in_data_s;
    end

    // ------------------------------------------------------------------
    // Priority tree (lowest index has priority), pipelined
    // fw[l] : found flag per node at level l
    // iw[l] : index per node at level l (packed, node i at [i*BB +: BB])
    // ------------------------------------------------------------------
    wire [NN-1:0]               fw [0:LV];
    wire [NN*BinBits_c-1:0]     iw [0:LV];

    assign fw[0] = d_pad;
    assign iw[0] = '0;

    genvar l;
    generate
        for (l = 1; l <= LV; l++) begin : g_lvl
            localparam logic [BinBits_c-1:0] BITV = BinBits_c'(1) << (l - 1);
            localparam bit ISB = (PlRegs_g > 0) && (l < LV) && ((l % GRP) == 0);

            logic [NN-1:0]           fc;
            logic [NN*BinBits_c-1:0] ic;

            always_comb begin : c_blk
                logic                    flo, fhi;
                logic [BinBits_c-1:0]    il, ih;
                fc = '0;
                ic = '0;
                for (int i = 0; i < (NN >> l); i++) begin
                    flo = fw[l-1][2*i];
                    fhi = fw[l-1][2*i+1];
                    il  = iw[l-1][(2*i)*BinBits_c +: BinBits_c];
                    ih  = iw[l-1][(2*i+1)*BinBits_c +: BinBits_c];
                    fc[i] = flo | fhi;
                    if (flo)
                        ic[i*BinBits_c +: BinBits_c] = il;
                    else
                        ic[i*BinBits_c +: BinBits_c] = ih | BITV;
                end
            end

            if (ISB) begin : g_reg
                logic [NN-1:0]           fq;
                logic [NN*BinBits_c-1:0] iq;
                always_ff @(posedge Clk or posedge Rst) begin
                    if (Rst) begin
                        fq <= '0;
                        iq <= '0;
                    end else begin
                        fq <= fc;
                        iq <= ic;
                    end
                end
                assign fw[l] = fq;
                assign iw[l] = iq;
            end else begin : g_wire
                assign fw[l] = fc;
                assign iw[l] = ic;
            end
        end
    endgenerate

    // Final combinational result from tree root
    logic [BinBits_c-1:0] idx_c;
    logic                 found_c;

    assign found_c = fw[LV][0];
    assign idx_c   = found_c ? iw[LV][BinBits_c-1:0] : '0;

    // ------------------------------------------------------------------
    // Valid pipeline: one register per pipeline boundary
    // ------------------------------------------------------------------
    wire [NB:0] vp;
    assign vp[0] = in_valid_s;

    genvar k;
    generate
        for (k = 0; k < NB; k++) begin : g_v
            logic vr;
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) vr <= 1'b0;
                else     vr <= vp[k];
            end
            assign vp[k+1] = vr;
        end
    endgenerate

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
                    Out_FirstBit <= idx_c;
                    Out_Found    <= found_c;
                    Out_Valid    <= vp[NB];
                end
            end
        end else begin : g_outpass
            assign Out_FirstBit = idx_c;
            assign Out_Found    = found_c;
            assign Out_Valid    = vp[NB];
        end
    endgenerate

endmodule
