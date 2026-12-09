module cvdp_copilot_decode_firstbit #(
    parameter int InWidth_g = 32,
    parameter bit InReg_g   = 1'b1,
    parameter bit OutReg_g  = 1'b1,
    parameter int PlRegs_g  = 1
) (
    input  logic                             Clk,
    input  logic                             Rst,
    input  logic [InWidth_g-1:0]             In_Data,
    input  logic                             In_Valid,
    output logic [$clog2(InWidth_g)-1:0]     Out_FirstBit,
    output logic                             Out_Found,
    output logic                             Out_Valid
);

    // ------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------
    localparam int BinBits_c  = (InWidth_g > 1) ? $clog2(InWidth_g) : 1;
    localparam int PadWidth_c = 1 << BinBits_c;

    // ------------------------------------------------------------------
    // Input stage
    // ------------------------------------------------------------------
    logic [InWidth_g-1:0] data_s;
    logic                 valid_s;

    generate
        if (InReg_g) begin : gen_in_reg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    data_s  <= '0;
                    valid_s <= 1'b0;
                end else begin
                    data_s  <= In_Data;
                    valid_s <= In_Valid;
                end
            end
        end else begin : gen_in_bypass
            assign data_s  = In_Data;
            assign valid_s = In_Valid;
        end
    endgenerate

    // ------------------------------------------------------------------
    // Padding to nearest power of two
    // ------------------------------------------------------------------
    logic [PadWidth_c-1:0] pad_d;

    always_comb begin
        pad_d = '0;
        pad_d[InWidth_g-1:0] = data_s;
    end

    // ------------------------------------------------------------------
    // First-bit decode function
    // Returns {found, index}. Iterating from MSB to LSB means the last
    // assignment corresponds to the lowest set bit.
    // ------------------------------------------------------------------
    function automatic logic [BinBits_c:0] first_bit_decode(input logic [PadWidth_c-1:0] d);
        logic                 found;
        logic [BinBits_c-1:0] idx;
        begin
            found = 1'b0;
            idx   = '0;
            for (int i = PadWidth_c - 1; i >= 0; i--) begin
                if (d[i]) begin
                    idx   = i[BinBits_c-1:0];
                    found = 1'b1;
                end
            end
            first_bit_decode = {found, idx};
        end
    endfunction

    logic [BinBits_c:0] dec_c;
    assign dec_c = first_bit_decode(pad_d);

    // ------------------------------------------------------------------
    // Decode pipeline: PlRegs_g+1 register stages
    // (PlRegs_g=0 -> 1 cycle detection, PlRegs_g=1 -> 2 cycles, ...)
    // ------------------------------------------------------------------
    logic [BinBits_c:0] pl_q [0:PlRegs_g];
    logic               pv_q [0:PlRegs_g];

    always_ff @(posedge Clk or posedge Rst) begin
        if (Rst) begin
            for (int k = 0; k <= PlRegs_g; k++) begin
                pl_q[k] <= '0;
                pv_q[k] <= 1'b0;
            end
        end else begin
            pl_q[0] <= dec_c;
            pv_q[0] <= valid_s;
            for (int k = 1; k <= PlRegs_g; k++) begin
                pl_q[k] <= pl_q[k-1];
                pv_q[k] <= pv_q[k-1];
            end
        end
    end

    logic [BinBits_c:0] final_c;
    logic               final_valid_c;
    assign final_c       = pl_q[PlRegs_g];
    assign final_valid_c = pv_q[PlRegs_g];

    logic [BinBits_c-1:0] fb_c;
    logic                 fnd_c;
    logic                 val_c;

    assign fb_c  = final_c[BinBits_c-1:0];
    assign fnd_c = final_c[BinBits_c];
    assign val_c = final_valid_c;

    // ------------------------------------------------------------------
    // Output stage
    // ------------------------------------------------------------------
    generate
        if (OutReg_g) begin : gen_out_reg
            always_ff @(posedge Clk or posedge Rst) begin
                if (Rst) begin
                    Out_FirstBit <= '0;
                    Out_Found    <= 1'b0;
                    Out_Valid    <= 1'b0;
                end else begin
                    Out_FirstBit <= fb_c;
                    Out_Found    <= fnd_c;
                    Out_Valid    <= val_c;
                end
            end
        end else begin : gen_out_bypass
            assign Out_FirstBit = fb_c;
            assign Out_Found    = fnd_c;
            assign Out_Valid    = val_c;
        end
    endgenerate

endmodule
