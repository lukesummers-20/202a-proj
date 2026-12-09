module cvdp_copilot_decode_firstbit #(
    parameter int InWidth_g = 32,
    parameter int InReg_g   = 1,
    parameter int OutReg_g  = 1,
    parameter int PlRegs_g  = 1
)(
    input  logic                                                    Clk,
    input  logic                                                    Rst,
    input  logic [InWidth_g-1:0]                                    In_Data,
    input  logic                                                    In_Valid,
    output logic [(($clog2(InWidth_g) < 1) ? 1 : $clog2(InWidth_g))-1:0] Out_FirstBit,
    output logic                                                    Out_Found,
    output logic                                                    Out_Valid
);

    localparam int BinBits_c = ($clog2(InWidth_g) < 1) ? 1 : $clog2(InWidth_g);
    localparam int PadW_c    = 2 ** BinBits_c;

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
            always_comb begin
                data_s  = In_Data;
                valid_s = In_Valid;
            end
        end
    endgenerate

    // ------------------------------------------------------------------
    // Padding and first bit detection
    // ------------------------------------------------------------------
    logic [PadW_c-1:0]    data_pad;
    logic [BinBits_c-1:0] fb_c;
    logic                 found_c;

    always_comb begin
        data_pad = '0;
        data_pad[InWidth_g-1:0] = data_s;
    end

    always_comb begin
        fb_c    = '0;
        found_c = 1'b0;
        for (int i = PadW_c-1; i >= 0; i--) begin
            if (data_pad[i]) begin
                fb_c    = BinBits_c'(i);
                found_c = 1'b1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Pipeline registers
    // ------------------------------------------------------------------
    logic [BinBits_c-1:0] pl_fb    [0:PlRegs_g];
    logic                 pl_found [0:PlRegs_g];
    logic                 pl_valid [0:PlRegs_g];

    always_comb begin
        pl_fb[0]    = fb_c;
        pl_found[0] = found_c;
        pl_valid[0] = valid_s;
    end

    genvar s;
    generate
        for (s = 1; s <= PlRegs_g; s++) begin : g_pl
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    pl_fb[s]    <= '0;
                    pl_found[s] <= 1'b0;
                    pl_valid[s] <= 1'b0;
                end else begin
                    pl_fb[s]    <= pl_fb[s-1];
                    pl_found[s] <= pl_found[s-1];
                    pl_valid[s] <= pl_valid[s-1];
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
                    Out_Valid    <= pl_valid[PlRegs_g];
                end
            end
        end else begin : g_nooutreg
            always_comb begin
                Out_FirstBit = pl_fb[PlRegs_g];
                Out_Found    = pl_found[PlRegs_g];
                Out_Valid    = pl_valid[PlRegs_g];
            end
        end
    endgenerate

endmodule
