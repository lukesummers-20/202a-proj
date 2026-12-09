module cvdp_copilot_decode_firstbit #(
    parameter int InWidth_g = 32,
    parameter int InReg_g   = 1,
    parameter int OutReg_g  = 1,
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
    localparam int PadW_c    = 1 << BinBits_c;

    // Decide after which tree level a pipeline register is inserted
    function automatic int isReg(input int l);
        int k;
        isReg = 0;
        for (k = 1; k <= PlRegs_g; k++) begin
            if (l == (k * BinBits_c) / (PlRegs_g + 1)) isReg = 1;
        end
    endfunction

    //------------------------------------------------------------------
    // Input stage (optional register) + padding
    //------------------------------------------------------------------
    logic [PadW_c-1:0] data0;
    logic              vld0;

    generate
        if (InReg_g != 0) begin : g_inreg
            logic [InWidth_g-1:0] data_r;
            logic                 vld_r;
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    data_r <= '0;
                    vld_r  <= 1'b0;
                end else begin
                    data_r <= In_Data;
                    vld_r  <= In_Valid;
                end
            end
            assign data0 = data_r;   // zero extension to padded width
            assign vld0  = vld_r;
        end else begin : g_noinreg
            assign data0 = In_Data;  // zero extension to padded width
            assign vld0  = In_Valid;
        end
    endgenerate

    //------------------------------------------------------------------
    // Binary reduction tree with distributed pipeline registers
    //------------------------------------------------------------------
    wire [PadW_c-1:0]    f_lvl  [0:BinBits_c];
    wire [BinBits_c-1:0] ix_lvl [0:BinBits_c][0:PadW_c-1];
    wire                 v_lvl  [0:BinBits_c];

    assign f_lvl[0] = data0;
    assign v_lvl[0] = vld0;

    genvar gi, gl, gn;
    generate
        for (gi = 0; gi < PadW_c; gi++) begin : g_lvl0
            assign ix_lvl[0][gi] = '0;
        end

        for (gl = 1; gl <= BinBits_c; gl++) begin : g_lvl
            localparam int Nodes_c = PadW_c >> gl;

            // valid propagation
            if (isReg(gl) != 0) begin : g_vreg
                logic v_r;
                always_ff @(posedge Clk or posedge Rst) begin
                    if (Rst) v_r <= 1'b0;
                    else     v_r <= v_lvl[gl-1];
                end
                assign v_lvl[gl] = v_r;
            end else begin : g_vcomb
                assign v_lvl[gl] = v_lvl[gl-1];
            end

            for (gn = 0; gn < Nodes_c; gn++) begin : g_node
                logic                 fL, fH, found_c;
                logic [BinBits_c-1:0] idx_c;

                assign fL      = f_lvl[gl-1][2*gn];
                assign fH      = f_lvl[gl-1][2*gn+1];
                assign found_c = fL | fH;

                always_comb begin
                    if (fL)
                        idx_c = ix_lvl[gl-1][2*gn];
                    else if (fH)
                        idx_c = ix_lvl[gl-1][2*gn+1] | (BinBits_c'(1) << (gl-1));
                    else
                        idx_c = '0;
                end

                if (isReg(gl) != 0) begin : g_reg
                    logic                 found_r;
                    logic [BinBits_c-1:0] idx_r;
                    always_ff @(posedge Clk or posedge Rst) begin
                        if (Rst) begin
                            found_r <= 1'b0;
                            idx_r   <= '0;
                        end else begin
                            found_r <= found_c;
                            idx_r   <= idx_c;
                        end
                    end
                    assign f_lvl[gl][gn]  = found_r;
                    assign ix_lvl[gl][gn] = idx_r;
                end else begin : g_comb
                    assign f_lvl[gl][gn]  = found_c;
                    assign ix_lvl[gl][gn] = idx_c;
                end
            end

            if (Nodes_c < PadW_c) begin : g_unused
                assign f_lvl[gl][PadW_c-1:Nodes_c] = '0;
            end
        end
    endgenerate

    //------------------------------------------------------------------
    // Output stage (optional register)
    //------------------------------------------------------------------
    generate
        if (OutReg_g != 0) begin : g_outreg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    Out_FirstBit <= '0;
                    Out_Found    <= 1'b0;
                    Out_Valid    <= 1'b0;
                end else begin
                    Out_FirstBit <= ix_lvl[BinBits_c][0];
                    Out_Found    <= f_lvl[BinBits_c][0];
                    Out_Valid    <= v_lvl[BinBits_c];
                end
            end
        end else begin : g_nooutreg
            assign Out_FirstBit = ix_lvl[BinBits_c][0];
            assign Out_Found    = f_lvl[BinBits_c][0];
            assign Out_Valid    = v_lvl[BinBits_c];
        end
    endgenerate

endmodule
