// ============================================================================
// Module      : static_branch_predict
// Description : Combinational static branch predictor for the instruction
//               fetch stage. Accepts a 32-bit uncompressed RV32I branch/jump
//               instruction (or the 32-bit decompressed form of an RV32C
//               C.J / C.JAL / C.BEQZ / C.BNEZ instruction) and predicts:
//                 - Jumps (JAL, JALR, and decompressed C.J / C.JAL) : always taken
//                 - Branches (BXXX and decompressed C.BEQZ / C.BNEZ) : taken
//                                    if the offset sign bit is 1 (backward),
//                                    otherwise not taken
//               Target address = fetch_pc_i + sign-extended immediate.
//               Any other instruction, or fetch_valid_i == 0, is not taken.
// ============================================================================
module static_branch_predict (
    input  logic [31:0] fetch_rdata_i,        // Fetched 32-bit instruction
    input  logic [31:0] fetch_pc_i,           // PC of the fetched instruction
    input  logic        fetch_valid_i,        // Instruction validity (active high)

    output logic        predict_branch_taken_o, // Predicted taken (active high)
    output logic [31:0] predict_branch_pc_o     // Predicted target address
);

    // -----------------------------------------------------------------------
    // Localparams
    // -----------------------------------------------------------------------
    localparam logic [6:0] OPCODE_BRANCH = 7'h63;
    localparam logic [6:0] OPCODE_JAL    = 7'h6F;
    localparam logic [6:0] OPCODE_JALR   = 7'h67;

    // Branch funct3 encodings
    localparam logic [2:0] FUNCT3_BEQ  = 3'b000;
    localparam logic [2:0] FUNCT3_BNE  = 3'b001;
    localparam logic [2:0] FUNCT3_BLT  = 3'b100;
    localparam logic [2:0] FUNCT3_BGE  = 3'b101;
    localparam logic [2:0] FUNCT3_BLTU = 3'b110;
    localparam logic [2:0] FUNCT3_BGEU = 3'b111;

    // -----------------------------------------------------------------------
    // Instruction alias and field extraction
    // -----------------------------------------------------------------------
    logic [31:0] instr;
    logic [6:0]  opcode;
    logic [2:0]  funct3;

    assign instr  = fetch_rdata_i;
    assign opcode = instr[6:0];
    assign funct3 = instr[14:12];

    // -----------------------------------------------------------------------
    // Immediate extraction and sign extension
    // -----------------------------------------------------------------------
    // JAL: imm[20|10:1|11|19:12], offset = sign-extended, LSB = 0
    logic [31:0] imm_j_type;
    assign imm_j_type = {{12{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};

    // Branch (B-type): imm[12|10:5] at [31:25], imm[4:1|11] at [11:7]
    logic [31:0] imm_b_type;
    assign imm_b_type = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

    // JALR (I-type): imm[11:0] at [31:20], sign-extended
    logic [31:0] imm_i_type;
    assign imm_i_type = {{20{instr[31]}}, instr[31:20]};

    // Compressed C.J / C.JAL and C.BEQZ / C.BNEZ are presented to this module
    // in their decompressed 32-bit form (JAL / BXXX opcodes), so their
    // immediates are identical to the uncompressed formats above.
    logic [31:0] imm_cj_type;
    logic [31:0] imm_cb_type;
    assign imm_cj_type = imm_j_type;
    assign imm_cb_type = imm_b_type;

    // -----------------------------------------------------------------------
    // Instruction type decoding
    // -----------------------------------------------------------------------
    logic instr_j;        // JAL  (also decompressed C.J / C.JAL)
    logic instr_jalr;     // JALR
    logic instr_b;        // Conditional branch (BEQ/BNE/BLT/BGE/BLTU/BGEU)
    logic instr_b_taken;  // Offset is negative -> backward branch -> predict taken
    logic instr_supported;

    logic branch_funct3_valid;
    assign branch_funct3_valid = (funct3 == FUNCT3_BEQ)  ||
                                 (funct3 == FUNCT3_BNE)  ||
                                 (funct3 == FUNCT3_BLT)  ||
                                 (funct3 == FUNCT3_BGE)  ||
                                 (funct3 == FUNCT3_BLTU) ||
                                 (funct3 == FUNCT3_BGEU);

    assign instr_j    = (opcode == OPCODE_JAL);
    assign instr_jalr = (opcode == OPCODE_JALR) && (funct3 == 3'b000);
    assign instr_b    = (opcode == OPCODE_BRANCH) && branch_funct3_valid;

    // Offset-based static prediction: negative offset (sign bit set) -> taken
    assign instr_b_taken = imm_b_type[31];

    assign instr_supported = instr_j | instr_jalr | instr_b;

    // -----------------------------------------------------------------------
    // Branch immediate selection
    // -----------------------------------------------------------------------
    logic [31:0] branch_imm;
    always_comb begin
        if (instr_j)
            branch_imm = imm_cj_type;   // JAL / C.J / C.JAL
        else if (instr_b)
            branch_imm = imm_cb_type;   // BXXX / C.BEQZ / C.BNEZ
        else
            branch_imm = imm_i_type;    // JALR (offset form, per specification)
    end

    // -----------------------------------------------------------------------
    // Target address calculation
    // -----------------------------------------------------------------------
    logic [31:0] target_pc;
    assign target_pc = fetch_pc_i + branch_imm;

    // -----------------------------------------------------------------------
    // Prediction logic
    //   - Jumps are always predicted taken
    //   - Branches are predicted taken when the offset is negative
    //   - Only valid, supported instructions can be predicted taken
    // -----------------------------------------------------------------------
    logic predict_taken;
    always_comb begin
        predict_taken = 1'b0;
        if (fetch_valid_i && instr_supported) begin
            if (instr_j || instr_jalr)
                predict_taken = 1'b1;
            else if (instr_b)
                predict_taken = instr_b_taken;
        end
    end

    // -----------------------------------------------------------------------
    // Outputs
    // -----------------------------------------------------------------------
    assign predict_branch_taken_o = predict_taken;
    assign predict_branch_pc_o    = target_pc;

endmodule
