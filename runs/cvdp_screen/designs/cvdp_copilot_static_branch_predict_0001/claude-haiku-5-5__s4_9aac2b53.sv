// static_branch_predict.sv
// Static branch/jump predictor for RV32I (uncompressed) control-transfer
// instructions. Purely combinational.
//
// Prediction policy:
//   - JAL, JALR          : always predicted taken
//   - BEQ/BNE/BLT/BGE/BLTU/BGEU : predicted taken if offset is negative
//                          (backward branch, sign bit = 1), else not taken
//   - All other instructions, or fetch_valid_i == 0 : not taken
//
// Target address:
//   - Taken   : fetch_pc_i + sign-extended immediate
//   - Not taken: fetch_pc_i + 4 (sequential next PC)
//
// Note: the JALR register operand (rs1) is not an input of this module, so the
// JALR target is computed as fetch_pc_i + sign-extended 12-bit offset, as
// required by the interface definition of this predictor.
//
// Compressed (C.J, C.JAL, C.BEQZ, C.BNEZ) instructions are expected to arrive
// already decompressed into their 32-bit RV32I equivalents (JAL / BXXX), so
// they are handled through the uncompressed decode paths.

module static_branch_predict (
    input  logic [31:0] fetch_rdata_i,
    input  logic [31:0] fetch_pc_i,
    input  logic        fetch_valid_i,
    output logic        predict_branch_taken_o,
    output logic [31:0] predict_branch_pc_o
);

    // ------------------------------------------------------------------
    // Localparams
    // ------------------------------------------------------------------
    localparam logic [6:0] OPCODE_BRANCH = 7'h63;
    localparam logic [6:0] OPCODE_JAL    = 7'h6F;
    localparam logic [6:0] OPCODE_JALR   = 7'h67;

    localparam logic [2:0] FUNCT3_BEQ  = 3'b000;
    localparam logic [2:0] FUNCT3_BNE  = 3'b001;
    localparam logic [2:0] FUNCT3_BLT  = 3'b100;
    localparam logic [2:0] FUNCT3_BGE  = 3'b101;
    localparam logic [2:0] FUNCT3_BLTU = 3'b110;
    localparam logic [2:0] FUNCT3_BGEU = 3'b111;
    localparam logic [2:0] FUNCT3_JALR = 3'b000;

    // ------------------------------------------------------------------
    // Instruction alias and field extraction
    // ------------------------------------------------------------------
    logic [31:0] instr;
    logic [6:0]  opcode;
    logic [2:0]  funct3;

    assign instr  = fetch_rdata_i;
    assign opcode = instr[6:0];
    assign funct3 = instr[14:12];

    // ------------------------------------------------------------------
    // Immediate extraction and sign extension
    // ------------------------------------------------------------------
    // JAL: imm[20|10:1|11|19:12], offset = sext(imm) << 1
    logic [31:0] imm_j_type;
    assign imm_j_type = {{11{instr[31]}}, instr[31], instr[19:12],
                         instr[20], instr[30:21], 1'b0};

    // BXXX: imm[12|10:5] in [31:25], imm[4:1|11] in [11:7], offset = sext(imm) << 1
    logic [31:0] imm_b_type;
    assign imm_b_type = {{19{instr[31]}}, instr[31], instr[7],
                         instr[30:25], instr[11:8], 1'b0};

    // JALR: imm[11:0] in [31:20], sign-extended
    logic [31:0] imm_i_type;
    assign imm_i_type = {{20{instr[31]}}, instr[31:20]};

    // Compressed forms are decompressed externally; after decompression they
    // are identical to the uncompressed JAL / BXXX immediates.
    logic [31:0] imm_cj_type;
    logic [31:0] imm_cb_type;
    assign imm_cj_type = imm_j_type;
    assign imm_cb_type = imm_b_type;

    // ------------------------------------------------------------------
    // Instruction type decoding
    // ------------------------------------------------------------------
    logic instr_j;       // JAL
    logic instr_jalr;    // JALR
    logic instr_b;       // conditional branch (valid funct3)
    logic instr_cj;      // compressed jump (not produced here; decompressed upstream)
    logic instr_cb;      // compressed branch (not produced here; decompressed upstream)
    logic instr_b_taken; // branch predicted taken (negative offset)

    logic funct3_is_branch;
    assign funct3_is_branch = (funct3 == FUNCT3_BEQ)  |
                              (funct3 == FUNCT3_BNE)  |
                              (funct3 == FUNCT3_BLT)  |
                              (funct3 == FUNCT3_BGE)  |
                              (funct3 == FUNCT3_BLTU) |
                              (funct3 == FUNCT3_BGEU);

    assign instr_j    = (opcode == OPCODE_JAL);
    assign instr_jalr = (opcode == OPCODE_JALR) && (funct3 == FUNCT3_JALR);
    assign instr_b    = (opcode == OPCODE_BRANCH) && funct3_is_branch;

    // Only uncompressed instructions reach this module.
    assign instr_cj = 1'b0;
    assign instr_cb = 1'b0;

    // Offset-based static prediction: backward (negative offset) => taken
    assign instr_b_taken = instr_b & instr[31];

    // ------------------------------------------------------------------
    // Branch immediate selection
    // ------------------------------------------------------------------
    logic [31:0] branch_imm;
    always_comb begin
        if (instr_b)
            branch_imm = imm_b_type;
        else if (instr_j | instr_cj)
            branch_imm = instr_cj ? imm_cj_type : imm_j_type;
        else
            branch_imm = imm_i_type;   // JALR
    end

    // ------------------------------------------------------------------
    // Prediction decision
    // ------------------------------------------------------------------
    logic predict_taken;
    assign predict_taken = fetch_valid_i &
                           (instr_j | instr_cj | instr_jalr | instr_b_taken);

    // ------------------------------------------------------------------
    // Target address calculation
    // ------------------------------------------------------------------
    logic [31:0] target_pc;
    logic [31:0] seq_pc;
    assign target_pc = fetch_pc_i + branch_imm;
    assign seq_pc    = fetch_pc_i + 32'd4;

    // ------------------------------------------------------------------
    // Outputs
    // ------------------------------------------------------------------
    assign predict_branch_taken_o = predict_taken;
    assign predict_branch_pc_o    = predict_taken ? target_pc : seq_pc;

endmodule
