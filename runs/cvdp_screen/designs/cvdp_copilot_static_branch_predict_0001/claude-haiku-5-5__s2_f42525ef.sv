// ============================================================================
// Module    : static_branch_predict
// Description: Combinational static branch predictor for the IF stage.
//   - JAL, JALR, C.J, C.JAL (via decompressed form) : always predicted taken.
//   - BXXX (BEQ/BNE/BLT/BGE/BLTU/BGEU) and C.BEQZ/C.BNEZ (via decompressed
//     form): predicted taken if the branch offset is negative (sign bit = 1),
//     otherwise predicted not-taken.
//   - Target address = fetch_pc_i + sign-extended immediate.
//   - Inputs are expected to be uncompressed 32-bit instructions. The
//     instruction decompressor is outside the scope of this module.
// Note      : JALR has no register-file access in this interface, so the
//             predicted target uses fetch_pc_i + sign-extended imm[11:0]
//             as specified by the static prediction algorithm.
// ============================================================================

module static_branch_predict (
    input  logic [31:0] fetch_rdata_i,        // Fetched (uncompressed) instruction
    input  logic [31:0] fetch_pc_i,           // PC of the fetched instruction
    input  logic        fetch_valid_i,        // Instruction valid indicator

    output logic        predict_branch_taken_o, // 1: predicted taken
    output logic [31:0] predict_branch_pc_o     // Predicted target address
);

    // -------------------------------------------------------------------------
    // Localparams
    // -------------------------------------------------------------------------
    localparam logic [6:0] OPCODE_BRANCH = 7'h63;
    localparam logic [6:0] OPCODE_JAL    = 7'h6F;
    localparam logic [6:0] OPCODE_JALR   = 7'h67;

    localparam logic [2:0] FUNCT3_BEQ    = 3'b000;
    localparam logic [2:0] FUNCT3_BNE    = 3'b001;
    localparam logic [2:0] FUNCT3_BLT    = 3'b100;
    localparam logic [2:0] FUNCT3_BGE    = 3'b101;
    localparam logic [2:0] FUNCT3_BLTU   = 3'b110;
    localparam logic [2:0] FUNCT3_BGEU   = 3'b111;

    localparam logic [2:0] FUNCT3_JALR   = 3'b000;

    // -------------------------------------------------------------------------
    // Instruction alias and field extraction
    // -------------------------------------------------------------------------
    logic [31:0] instr;
    logic [6:0]  opcode;
    logic [2:0]  funct3;

    assign instr  = fetch_rdata_i;
    assign opcode = instr[6:0];
    assign funct3 = instr[14:12];

    // -------------------------------------------------------------------------
    // Instruction type decoding
    // -------------------------------------------------------------------------
    logic branch_funct3_valid;
    logic instr_j;       // JAL   (also covers decompressed C.J / C.JAL)
    logic instr_jalr;    // JALR
    logic instr_b;       // BXXX  (also covers decompressed C.BEQZ / C.BNEZ)
    logic instr_cj;      // Compressed jump, in uncompressed form (= JAL)
    logic instr_cb;      // Compressed branch, in uncompressed form (= BXXX)
    logic instr_jump;    // Any unconditional jump (always predicted taken)
    logic instr_b_taken; // Branch offset negative -> predicted taken

    always_comb begin
        case (funct3)
            FUNCT3_BEQ,
            FUNCT3_BNE,
            FUNCT3_BLT,
            FUNCT3_BGE,
            FUNCT3_BLTU,
            FUNCT3_BGEU: branch_funct3_valid = 1'b1;
            default:     branch_funct3_valid = 1'b0;
        endcase
    end

    assign instr_j     = (opcode == OPCODE_JAL);
    assign instr_jalr  = (opcode == OPCODE_JALR) && (funct3 == FUNCT3_JALR);
    assign instr_b     = (opcode == OPCODE_BRANCH) && branch_funct3_valid;

    // Compressed forms are presented here in their decompressed 32-bit form,
    // so they map directly onto the uncompressed decodes above.
    assign instr_cj    = instr_j;
    assign instr_cb    = instr_b;

    assign instr_jump  = instr_j | instr_jalr;

    // -------------------------------------------------------------------------
    // Immediate extraction and sign extension
    // -------------------------------------------------------------------------
    logic [31:0] imm_j_type;     // JAL immediate
    logic [31:0] imm_b_type;     // Branch immediate
    logic [31:0] imm_i_type;     // JALR immediate
    logic [31:0] imm_cj_type;    // Compressed jump immediate (decompressed form)
    logic [31:0] imm_cb_type;    // Compressed branch immediate (decompressed form)
    logic [31:0] branch_imm;     // Selected immediate

    // JAL: imm[20|10:1|11|19:12], sign-extended
    assign imm_j_type  = {{12{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};

    // BXXX: imm[12|10:5|4:1|11], sign-extended
    assign imm_b_type  = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

    // JALR: imm[11:0], sign-extended
    assign imm_i_type  = {{20{instr[31]}}, instr[31:20]};

    assign imm_cj_type = imm_j_type;
    assign imm_cb_type = imm_b_type;

    always_comb begin
        if (instr_jalr)
            branch_imm = imm_i_type;
        else if (instr_cj)
            branch_imm = imm_cj_type;
        else if (instr_cb)
            branch_imm = imm_cb_type;
        else
            branch_imm = 32'h0000_0000;
    end

    // -------------------------------------------------------------------------
    // Branch direction prediction (static: backward taken, forward not-taken)
    // -------------------------------------------------------------------------
    assign instr_b_taken = instr_cb & imm_cb_type[31];

    // -------------------------------------------------------------------------
    // Output prediction logic
    // -------------------------------------------------------------------------
    always_comb begin
        if (!fetch_valid_i)
            predict_branch_taken_o = 1'b0;
        else if (instr_jump)
            predict_branch_taken_o = 1'b1;
        else
            predict_branch_taken_o = instr_b_taken;
    end

    assign predict_branch_pc_o = fetch_pc_i + branch_imm;

endmodule
