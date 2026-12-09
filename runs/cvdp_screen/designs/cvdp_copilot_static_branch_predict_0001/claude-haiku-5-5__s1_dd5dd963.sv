// ============================================================================
// Module    : static_branch_predict
// Description: Combinational static branch/jump predictor for the RISC-V
//              RV32I base ISA (JAL, JALR, BXXX). Compressed (RV32C) control
//              transfers are assumed to be decompressed upstream, so they
//              arrive here as their equivalent JAL / BXXX encodings.
//
//              Prediction policy:
//                - JAL, JALR          : always predicted taken
//                - BXXX               : predicted taken if offset is negative
//                                       (sign bit of the immediate is 1),
//                                       otherwise not taken
//                - All other opcodes  : not taken
//
//              Target address = fetch_pc_i + sign-extended immediate.
// ============================================================================
module static_branch_predict (
    input  logic [31:0] fetch_rdata_i,        // Fetched 32-bit instruction
    input  logic [31:0] fetch_pc_i,           // PC of the fetched instruction
    input  logic        fetch_valid_i,        // Instruction validity (active high)

    output logic        predict_branch_taken_o, // Predicted taken (active high)
    output logic [31:0] predict_branch_pc_o     // Predicted target address
);

    // ------------------------------------------------------------------------
    // Localparams
    // ------------------------------------------------------------------------
    localparam logic [6:0] OPCODE_BRANCH = 7'h63;
    localparam logic [6:0] OPCODE_JAL    = 7'h6F;
    localparam logic [6:0] OPCODE_JALR   = 7'h67;

    // ------------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------------
    logic [31:0] instr;
    logic [6:0]  opcode;
    logic [2:0]  funct3;

    logic [31:0] imm_j_type;     // JAL immediate, sign-extended
    logic [31:0] imm_b_type;     // Branch immediate, sign-extended
    logic [31:0] imm_jalr_type;  // JALR immediate, sign-extended
    logic [31:0] branch_imm;     // Selected immediate

    logic        instr_j;        // JAL
    logic        instr_jalr;     // JALR
    logic        instr_b;        // Conditional branch (valid funct3)
    logic        instr_b_taken;  // Offset negative -> predict taken
    logic        instr_jump_taken;
    logic        predict_taken;

    // ------------------------------------------------------------------------
    // Aliases and field extraction
    // ------------------------------------------------------------------------
    assign instr  = fetch_rdata_i;
    assign opcode = instr[6:0];
    assign funct3 = instr[14:12];

    // ------------------------------------------------------------------------
    // Immediate extraction and sign extension
    // ------------------------------------------------------------------------
    // JAL: imm[20|10:1|11|19:12], offset is multiple of 2
    assign imm_j_type = {{11{instr[31]}}, instr[31], instr[19:12], instr[20],
                         instr[30:21], 1'b0};

    // Branch: imm[12|10:5] in [31:25], imm[4:1|11] in [11:7]
    assign imm_b_type = {{19{instr[31]}}, instr[31], instr[7], instr[30:25],
                         instr[11:8], 1'b0};

    // JALR: imm[11:0] in [31:20]
    assign imm_jalr_type = {{20{instr[31]}}, instr[31:20]};

    // Select the immediate that applies to the decoded instruction
    always_comb begin
        if (instr_j)
            branch_imm = imm_j_type;
        else if (instr_b)
            branch_imm = imm_b_type;
        else
            branch_imm = imm_jalr_type;
    end

    // ------------------------------------------------------------------------
    // Instruction type decoding
    // ------------------------------------------------------------------------
    assign instr_j    = (opcode == OPCODE_JAL);
    assign instr_jalr = (opcode == OPCODE_JALR) && (funct3 == 3'b000);

    // Valid BXXX funct3 encodings: BEQ(000), BNE(001), BLT(100), BGE(101),
    // BLTU(110), BGEU(111). Encodings 010 and 011 are reserved.
    assign instr_b = (opcode == OPCODE_BRANCH) &&
                     (funct3 != 3'b010) && (funct3 != 3'b011);

    // ------------------------------------------------------------------------
    // Offset-based prediction for branches (backward branches taken)
    // ------------------------------------------------------------------------
    assign instr_b_taken = instr[31];

    // ------------------------------------------------------------------------
    // Jump / branch prediction decision
    // ------------------------------------------------------------------------
    assign instr_jump_taken = instr_j | instr_jalr;

    assign predict_taken = instr_jump_taken |
                           (instr_b & instr_b_taken);

    // ------------------------------------------------------------------------
    // Outputs
    // ------------------------------------------------------------------------
    assign predict_branch_taken_o = fetch_valid_i & predict_taken;
    assign predict_branch_pc_o    = fetch_pc_i + branch_imm;

endmodule
