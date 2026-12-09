// rtl/static_branch_predict.sv
//
// Static branch predictor for RV32I conditional branches and unconditional jumps.
//
// Prediction policy:
//   - JAL, JALR (and C.J / C.JAL / C.JR / C.JALR after decompression): always taken.
//   - Conditional branches (BXXX, and C.BEQZ / C.BNEZ after decompression):
//     taken when the offset sign bit is 1 (backward branch), not taken otherwise.
//
// Target address:
//   predict_branch_pc_o = fetch_pc_i + sign-extended offset/immediate.
//   For JALR the true target depends on rs1, which is not an input of this
//   module, so the PC-relative approximation (pc + sign-extended imm12) from
//   the specification is used.
//
// Purely combinational; no state elements.

module static_branch_predict (
    input  logic [31:0] fetch_rdata_i,     // 32-bit (uncompressed) fetched instruction
    input  logic [31:0] fetch_pc_i,        // PC of the fetched instruction
    input  logic        fetch_valid_i,     // instruction valid

    output logic        predict_branch_taken_o, // 1 = predicted taken
    output logic [31:0] predict_branch_pc_o     // predicted target address
);

    // ------------------------------------------------------------------
    // Localparams
    // ------------------------------------------------------------------
    localparam logic [6:0] OPCODE_BRANCH = 7'h63;
    localparam logic [6:0] OPCODE_JAL    = 7'h6F;
    localparam logic [6:0] OPCODE_JALR   = 7'h67;
    localparam logic [2:0] FUNCT3_JALR   = 3'b000;

    // ------------------------------------------------------------------
    // Aliases
    // ------------------------------------------------------------------
    logic [31:0] instr;
    assign instr = fetch_rdata_i;

    // ------------------------------------------------------------------
    // Instruction type decoding
    // ------------------------------------------------------------------
    logic instr_j;       // JAL
    logic instr_jalr;    // JALR
    logic instr_b;       // conditional branch (BEQ/BNE/BLT/BGE/BLTU/BGEU)
    logic instr_b_taken; // offset negative -> predicted taken (for branches)

    assign instr_j    = (instr[6:0] == OPCODE_JAL);
    assign instr_jalr = (instr[6:0] == OPCODE_JALR) && (instr[14:12] == FUNCT3_JALR);
    assign instr_b    = (instr[6:0] == OPCODE_BRANCH);

    // Offset-based static prediction: backward (negative offset) => taken
    assign instr_b_taken = instr[31];

    // ------------------------------------------------------------------
    // Immediate extraction and sign extension
    // ------------------------------------------------------------------
    // JAL: imm[20|10:1|11|19:12], offset = sext(imm) << 1 (21-bit signed)
    logic [31:0] imm_j_type;
    assign imm_j_type = {{11{instr[31]}}, instr[31], instr[19:12], instr[20],
                         instr[30:21], 1'b0};

    // Conditional branch: imm[12|10:5|4:1|11], offset = sext(imm) << 1 (13-bit signed)
    logic [31:0] imm_b_type;
    assign imm_b_type = {{19{instr[31]}}, instr[31], instr[7], instr[30:25],
                         instr[11:8], 1'b0};

    // JALR: imm[11:0], sign-extended (12-bit signed)
    logic [31:0] imm_i_type;
    assign imm_i_type = {{20{instr[31]}}, instr[31:20]};

    // Selected immediate / offset
    logic [31:0] branch_imm;
    assign branch_imm = instr_b    ? imm_b_type :
                        instr_jalr ? imm_i_type :
                                     imm_j_type;

    // ------------------------------------------------------------------
    // Prediction logic
    // ------------------------------------------------------------------
    logic is_jump;
    logic is_taken_branch;
    logic [31:0] target_pc;

    assign is_jump          = instr_j | instr_jalr;          // always taken
    assign is_taken_branch  = instr_b & instr_b_taken;       // backward branch

    assign target_pc = fetch_pc_i + branch_imm;

    assign predict_branch_taken_o = fetch_valid_i & (is_jump | is_taken_branch);
    assign predict_branch_pc_o    = target_pc;

endmodule
