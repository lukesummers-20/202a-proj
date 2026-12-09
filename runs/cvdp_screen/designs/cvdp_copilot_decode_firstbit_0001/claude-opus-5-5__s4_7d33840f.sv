module cvdp_copilot_decode_firstbit #(
    parameter int InWidth_g = 32,
    parameter int InReg_g   = 1,
    parameter int OutReg_g  = 1,
    parameter int PlRegs_g  = 1
) (
    input  logic                                            Clk,
    input  logic                                            Rst,
    input  logic [InWidth_g-1:0]                            In_Data,
    input  logic                                            In_Valid,
    output logic [((InWidth_g>1)?$clog2(InWidth_g):1)-1:0]  Out_FirstBit,
    output logic                                            Out_Found,
    output logic                                            Out_Valid
);

    localparam int BinBits_c  = (InWidth_g > 1) ? $clog2(InWidth_g) : 1;
    localparam int PadWidth_c = 2 ** BinBits_c;

    // ------------------------------------------------------------------
    // Input stage
    // ------------------------------------------------------------------
    logic [InWidth_g-1:0] data_s;
    logic                 valid_s;

    generate
        if (InReg_g != 0) begin : g_inreg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    data_s  <= '0;
                    valid_s <= 1'b0;
                end else begin
                    data_s  <= In_Data;
                    valid_s <= In_Valid;
                end
            end
        end else begin : g_noinreg
            assign data_s  = In_Data;
            assign valid_s = In_Valid;
        end
    endgenerate

    // ------------------------------------------------------------------
    // First bit detection (padded to power of two)
    // ------------------------------------------------------------------
    logic [PadWidth_c-1:0] padded_s;
    logic [BinBits_c-1:0]  fb_comb;
    logic                  found_comb;

    always_comb begin
        padded_s = '0;
        padded_s[InWidth_g-1:0] = data_s;
        fb_comb    = '0;
        found_comb = |padded_s;
        for (int i = PadWidth_c-1; i >= 0; i--) begin
            if (padded_s[i]) begin
                fb_comb = i[BinBits_c-1:0];
            end
        end
    end

    // ------------------------------------------------------------------
    // Pipeline stages
    // ------------------------------------------------------------------
    logic [BinBits_c-1:0] pl_fb    [0:PlRegs_g];
    logic                 pl_found [0:PlRegs_g];
    logic                 pl_vld   [0:PlRegs_g];

    assign pl_fb[0]    = fb_comb;
    assign pl_found[0] = found_comb;
    assign pl_vld[0]   = valid_s;

    genvar s;
    generate
        for (s = 1; s <= PlRegs_g; s++) begin : g_pl
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    pl_fb[s]    <= '0;
                    pl_found[s] <= 1'b0;
                    pl_vld[s]   <= 1'b0;
                end else begin
                    pl_fb[s]    <= pl_fb[s-1];
                    pl_found[s] <= pl_found[s-1];
                    pl_vld[s]   <= pl_vld[s-1];
                end
            end
        end
    endgenerate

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
                    Out_FirstBit <= pl_fb[PlRegs_g];
                    Out_Found    <= pl_found[PlRegs_g];
                    Out_Valid    <= pl_vld[PlRegs_g];
                end
            end
        end else begin : g_nooutreg
            assign Out_FirstBit = pl_fb[PlRegs_g];
            assign Out_Found    = pl_found[PlRegs_g];
            assign Out_Valid    = pl_vld[PlRegs_g];
        end
    endgenerate

endmodule
