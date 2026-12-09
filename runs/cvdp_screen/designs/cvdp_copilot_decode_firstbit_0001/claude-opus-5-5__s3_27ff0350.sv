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

    localparam int BinBits_c = $clog2(InWidth_g);
    localparam int PW_c      = 2**BinBits_c;
    localparam int Stages_c  = PlRegs_g + 1;
    localparam int Step_c    = (BinBits_c + Stages_c - 1) / Stages_c;

    // Resolution (number of index bits resolved) after stage s
    function automatic int resAfter(input int st);
        int r;
        r = (st + 1) * Step_c;
        if (r > BinBits_c || st == Stages_c - 1)
            r = BinBits_c;
        return r;
    endfunction

    // ------------------------------------------------------------------
    // Input stage (optional register) + padding to power of two
    // ------------------------------------------------------------------
    logic [PW_c-1:0] data0;
    logic            valid0;

    generate
        if (InReg_g != 0) begin : g_inreg
            logic [InWidth_g-1:0] data_r;
            logic                 valid_r;
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    data_r  <= '0;
                    valid_r <= 1'b0;
                end else begin
                    data_r  <= In_Data;
                    valid_r <= In_Valid;
                end
            end
            always_comb begin
                data0 = '0;
                data0[InWidth_g-1:0] = data_r;
            end
            assign valid0 = valid_r;
        end else begin : g_noinreg
            always_comb begin
                data0 = '0;
                data0[InWidth_g-1:0] = In_Data;
            end
            assign valid0 = In_Valid;
        end
    endgenerate

    // ------------------------------------------------------------------
    // Decode stages
    // ------------------------------------------------------------------
    genvar s;
    generate
        for (s = 0; s < Stages_c; s++) begin : g_stage
            localparam int Bin  = (s == 0) ? 0 : resAfter(s - 1);
            localparam int Bout = resAfter(s);
            localparam int K    = 1 << (Bout - Bin);
            localparam int Nseg = 1 << (BinBits_c - Bout);

            // stage inputs
            logic [PW_c-1:0]                 sf;
            logic [PW_c-1:0][BinBits_c-1:0]  si;
            logic                            sv;
            // stage combinational outputs
            logic [PW_c-1:0]                 cf;
            logic [PW_c-1:0][BinBits_c-1:0]  ci;

            if (s == 0) begin : g_first
                assign sf = data0;
                assign si = '0;
                assign sv = valid0;
            end else begin : g_pl
                always_ff @(posedge Clk or posedge Rst) begin
                    if (Rst) begin
                        sf <= '0;
                        si <= '0;
                        sv <= 1'b0;
                    end else begin
                        sf <= g_stage[s-1].cf;
                        si <= g_stage[s-1].ci;
                        sv <= g_stage[s-1].sv;
                    end
                end
            end

            always_comb begin
                logic [BinBits_c-1:0] hi;
                cf = '0;
                ci = '0;
                for (int j = 0; j < Nseg; j++) begin
                    for (int k = K - 1; k >= 0; k--) begin
                        if (sf[j*K + k]) begin
                            hi    = BinBits_c'(k * (2**Bin));
                            cf[j] = 1'b1;
                            ci[j] = hi | si[j*K + k];
                        end
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------
    // Output stage (optional register)
    // ------------------------------------------------------------------
    logic [BinBits_c-1:0] res_idx;
    logic                 res_found;
    logic                 res_valid;

    assign res_idx   = g_stage[Stages_c-1].ci[0];
    assign res_found = g_stage[Stages_c-1].cf[0];
    assign res_valid = g_stage[Stages_c-1].sv;

    generate
        if (OutReg_g != 0) begin : g_outreg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    Out_FirstBit <= '0;
                    Out_Found    <= 1'b0;
                    Out_Valid    <= 1'b0;
                end else begin
                    Out_FirstBit <= res_idx;
                    Out_Found    <= res_found;
                    Out_Valid    <= res_valid;
                end
            end
        end else begin : g_nooutreg
            assign Out_FirstBit = res_idx;
            assign Out_Found    = res_found;
            assign Out_Valid    = res_valid;
        end
    endgenerate

endmodule
