// microcode_sequencer.sv
// Microcode sequencer: decodes a 5-bit opcode and drives a 4-bit control-store address (d_out).
// Contains the decoder, 16x4 LIFO stack with pointer, 4-bit program counter,
// auxiliary register, and 4-bit ripple-style adder with operand muxes.

module microcode_sequencer (
    input  logic       clk,
    input  logic       c_n_in,     // carry-in to arithmetic adder
    input  logic       c_inc_in,   // carry-in to PC incrementer
    input  logic       r_en,       // active low aux register enable
    input  logic       cc,         // active low condition code (must be low to decode)
    input  logic       ien,        // active low instruction enable
    input  logic [3:0] d_in,       // data bus input
    input  logic [4:0] instr_in,   // 5-bit opcode
    input  logic       oen,        // active low output enable
    output logic [3:0] d_out,      // 4-bit control store address
    output logic       c_n_out,    // adder carry out (high = carry)
    output logic       c_inc_out,  // PC incrementer carry out (high = carry)
    output logic       full,       // LIFO full flag
    output logic       empty       // LIFO empty flag
);

    // ------------------------------------------------------------------
    // Opcodes
    // ------------------------------------------------------------------
    localparam logic [4:0] OP_PRST = 5'b00000; // Program ReSeT
    localparam logic [4:0] OP_FPC  = 5'b00001; // Fetch PC
    localparam logic [4:0] OP_FR   = 5'b00010; // Fetch R
    localparam logic [4:0] OP_FD   = 5'b00011; // Fetch D
    localparam logic [4:0] OP_FRD  = 5'b00100; // Fetch R + D
    localparam logic [4:0] OP_PUSH = 5'b01011; // Push PC
    localparam logic [4:0] OP_POP  = 5'b01110; // Pop PC

    // ------------------------------------------------------------------
    // Instruction decoder
    // ------------------------------------------------------------------
    logic en;
    logic is_prst, is_fpc, is_fr, is_fd, is_frd, is_push, is_pop;

    assign en      = ~ien & ~cc;
    assign is_prst = en & (instr_in == OP_PRST);
    assign is_fpc  = en & (instr_in == OP_FPC);
    assign is_fr   = en & (instr_in == OP_FR);
    assign is_fd   = en & (instr_in == OP_FD);
    assign is_frd  = en & (instr_in == OP_FRD);
    assign is_push = en & (instr_in == OP_PUSH);
    assign is_pop  = en & (instr_in == OP_POP);

    // ------------------------------------------------------------------
    // Program counter
    // ------------------------------------------------------------------
    logic [3:0] pc_q;
    logic       inc_en;
    logic [4:0] pc_sum;

    assign inc_en = en & ~is_prst;
    assign pc_sum = {1'b0, pc_q} + {4'b0, (inc_en & c_inc_in)};
    assign c_inc_out = inc_en & pc_sum[4];

    always_ff @(posedge clk) begin
        if (is_prst)
            pc_q <= {3'b000, c_inc_in};
        else
            pc_q <= pc_sum[3:0];
    end

    // ------------------------------------------------------------------
    // LIFO stack (pointer + RAM)
    // ------------------------------------------------------------------
    logic [4:0] sp_q;
    logic [3:0] stack_mem [0:15];
    logic [3:0] pop_idx;
    logic [3:0] pop_data;

    assign full     = (sp_q == 5'd16);
    assign empty    = (sp_q == 5'd0);
    assign pop_idx  = sp_q[3:0] - 4'd1;
    assign pop_data = stack_mem[pop_idx];

    always_ff @(posedge clk) begin
        if (is_prst)
            sp_q <= 5'd0;
        else if (is_push && !full)
            sp_q <= sp_q + 5'd1;
        else if (is_pop && !empty)
            sp_q <= sp_q - 5'd1;
    end

    always_ff @(posedge clk) begin
        if (is_push && !full)
            stack_mem[sp_q[3:0]] <= pc_q;
    end

    // ------------------------------------------------------------------
    // Arithmetic: auxiliary register, operand muxes, adder
    // ------------------------------------------------------------------
    logic [3:0] aux_q;
    logic [3:0] a_op;
    logic [3:0] b_op;
    logic       cen;
    logic [4:0] sum5;

    assign a_op = (is_fd | is_frd) ? d_in : 4'b0000;
    assign b_op = is_fpc ? pc_q :
                  (is_fr | is_frd) ? aux_q : 4'b0000;
    assign cen  = is_frd;
    assign sum5 = {1'b0, a_op} + {1'b0, b_op} + {4'b0, (cen & c_n_in)};
    assign c_n_out = sum5[4];

    always_ff @(posedge clk) begin
        if (!r_en)
            aux_q <= sum5[3:0];
    end

    // ------------------------------------------------------------------
    // Output selection
    // ------------------------------------------------------------------
    logic [3:0] d_val;

    always_comb begin
        if (is_prst)
            d_val = 4'b0000;
        else if (is_pop)
            d_val = pop_data;
        else if (is_fpc | is_fr | is_fd | is_frd)
            d_val = sum5[3:0];
        else
            d_val = 4'b0000;
    end

    assign d_out = oen ? 4'b0000 : d_val;

endmodule
