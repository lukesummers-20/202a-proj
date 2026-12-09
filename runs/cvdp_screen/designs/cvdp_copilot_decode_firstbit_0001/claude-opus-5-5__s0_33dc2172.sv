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

    localparam int BinBits_c = (InWidth_g > 1) ? $clog2(InWidth_g) : 1;
    localparam int PW_c      = 1 << BinBits_c;
    localparam int Stages_c  = PlRegs_g + 1;

    // Decide whether a pipeline register is placed after tree level l
    function automatic bit is_reg(input int l);
        bit r;
        r = 1'b0;
        for (int k = 1; k <= PlRegs_g; k++) begin
            if ((l == (k * BinBits_c) / Stages_c) && (l > 0) && (l < BinBits_c))
                r = 1'b1;
        end
        return r;
    endfunction

    // ---------------------------------------------------------------
    // Input stage
    // ---------------------------------------------------------------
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

    // ---------------------------------------------------------------
    // Reduction tree with optional pipeline registers
    // ---------------------------------------------------------------
    genvar l;
    generate
        for (l = 0; l <= BinBits_c; l++) begin : g_lvl
            logic [PW_c-1:0]      f;
            logic [BinBits_c-1:0] ix [PW_c];
            logic                 v;

            if (l == 0) begin : g_first
                always_comb begin
                    f = '0;
                    f[InWidth_g-1:0] = data_s;
                    for (int n = 0; n < PW_c; n++) ix[n] = '0;
                    v = valid_s;
                end
            end else begin : g_next
                logic [PW_c-1:0]      cf;
                logic [BinBits_c-1:0] cix [PW_c];

                always_comb begin
                    cf = '0;
                    for (int n = 0; n < PW_c; n++) cix[n] = '0;
                    for (int n = 0; n < (PW_c >> l); n++) begin
                        cf[n] = g_lvl[l-1].f[2*n] | g_lvl[l-1].f[2*n+1];
                        if (g_lvl[l-1].f[2*n])
                            cix[n] = g_lvl[l-1].ix[2*n];
                        else if (g_lvl[l-1].f[2*n+1])
                            cix[n] = g_lvl[l-1].ix[2*n+1] | (BinBits_c'(1) << (l-1));
                        else
                            cix[n] = '0;
                    end
                end

                if (is_reg(l)) begin : g_reg
                    always_ff @(posedge Clk or posedge Rst) begin
                        if (Rst) begin
                            f <= '0;
                            for (int n = 0; n < PW_c; n++) ix[n] <= '0;
                            v <= 1'b0;
                        end else begin
                            f <= cf;
                            for (int n = 0; n < PW_c; n++) ix[n] <= cix[n];
                            v <= g_lvl[l-1].v;
                        end
                    end
                end else begin : g_comb
                    always_comb begin
                        f = cf;
                        for (int n = 0; n < PW_c; n++) ix[n] = cix[n];
                        v = g_lvl[l-1].v;
                    end
                end
            end
        end
    endgenerate

    logic [BinBits_c-1:0] res_idx;
    logic                 res_found;
    logic                 res_valid;

    assign res_idx   = g_lvl[BinBits_c].ix[0];
    assign res_found = g_lvl[BinBits_c].f[0];
    assign res_valid = g_lvl[BinBits_c].v;

    // ---------------------------------------------------------------
    // Output stage
    // ---------------------------------------------------------------
    generate
        if (OutReg_g != 0) begin : g_outreg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    Out_FirstBit <= '0;
                    Out_Found    <= 1'b0;
                    Out_Valid    <= 1'b0;
                end else begin
                    Out_FirstBit <= res_idx[$clog2(InWidth_g)-1:0];
                    Out_Found    <= res_found;
                    Out_Valid    <= res_valid;
                end
            end
        end else begin : g_nooutreg
            assign Out_FirstBit = res_idx[$clog2(InWidth_g)-1:0];
            assign Out_Found    = res_found;
            assign Out_Valid    = res_valid;
        end
    endgenerate

endmodule
