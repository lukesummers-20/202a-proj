// rtl/microcode_sequencer.sv
// Microcode sequencer: instruction decoder, PC, LIFO stack, aux register,
// operand muxes and 4-bit ripple-carry adder, all in one synthesizable module.

module microcode_sequencer (
    input  logic       clk,
    input  logic       c_n_in,     // carry-in to ripple-carry adder (gated by cen)
    input  logic       c_inc_in,   // carry-in to PC incrementer (gated by inc)
    input  logic       r_en,       // ACTIVE LOW aux register enable
    input  logic       cc,         // ACTIVE LOW condition code (decode qualifier)
    input  logic       ien,        // ACTIVE LOW instruction enable
    input  logic [3:0] d_in,       // data bus input
    input  logic [4:0] instr_in,   // 5-bit opcode
    input  logic       oen,        // ACTIVE LOW output enable
    output logic [3:0] d_out,      // 4-bit control store address
    output logic       c_n_out,    // adder carry out (HIGH = carry)
    output logic       c_inc_out,  // PC incrementer carry out (HIGH = carry)
    output logic       full,       // LIFO full  (pointer == 16)
    output logic       empty       // LIFO empty (pointer == 0)
);

    // ------------------------------------------------------------------
    // Opcodes
    // ------------------------------------------------------------------
    localparam logic [4:0] OP_PRST    = 5'b00000; // Program ReSeT
    localparam logic [4:0] OP_FETCH_PC= 5'b00001; // Fetch PC
    localparam logic [4:0] OP_FETCH_R = 5'b00010; // Fetch R
    localparam logic [4:0] OP_FETCH_D = 5'b00011; // Fetch D
    localparam logic [4:0] OP_FETCH_RD= 5'b00100; // Fetch R + D
    localparam logic [4:0] OP_PUSH_PC = 5'b01011; // Push PC
    localparam logic [4:0] OP_POP_PC  = 5'b01110; // Pop PC

    // ------------------------------------------------------------------
    // Instruction decoder (combinational)
    // ------------------------------------------------------------------
    logic       instr_en;
    logic       cen, rst, oe, inc, rsel, rce, pc_mux_sel;
    logic       push, pop, src_sel, stack_we;
    logic [1:0] a_mux_sel, b_mux_sel;

    assign instr_en = ~ien & ~cc;

    always_comb begin
        cen        = 1'b0;
        rst        = 1'b0;
        oe         = 1'b0;
        inc        = 1'b0;
        rsel       = 1'b0;
        rce        = 1'b0;
        pc_mux_sel = 1'b0;
        push       = 1'b0;
        pop        = 1'b0;
        src_sel    = 1'b1;   // 1: d_in, 0: pc
        stack_we   = 1'b0;
        a_mux_sel  = 2'b10;  // constant 0
        b_mux_sel  = 2'b10;  // constant 0

        if (instr_en) begin
            case (instr_in)
                OP_PRST: begin
                    rst        = 1'b1;
                    inc        = 1'b1;       // PC <= 0 + c_inc_in
                    pc_mux_sel = 1'b1;       // select adder sum (0)
                    oe         = 1'b1;
                    a_mux_sel  = 2'b10;
                    b_mux_sel  = 2'b10;
                end
                OP_FETCH_PC: begin
                    oe         = 1'b1;
                    a_mux_sel  = 2'b10;      // 0
                    b_mux_sel  = 2'b00;      // pc
                end
                OP_FETCH_R: begin
                    oe         = 1'b1;
                    a_mux_sel  = 2'b10;      // 0
                    b_mux_sel  = 2'b11;      // aux reg
                end
                OP_FETCH_D: begin
                    oe         = 1'b1;
                    a_mux_sel  = 2'b00;      // d_in
                    b_mux_sel  = 2'b10;      // 0
                end
                OP_FETCH_RD: begin
                    cen        = 1'b1;
                    oe         = 1'b1;
                    a_mux_sel  = 2'b00;      // d_in
                    b_mux_sel  = 2'b11;      // aux reg
                end
                OP_PUSH_PC: begin
                    oe         = 1'b1;
                    a_mux_sel  = 2'b10;      // 0
                    b_mux_sel  = 2'b00;      // pc (drives d_out)
                    push       = 1'b1;
                    stack_we   = 1'b1;
                    src_sel    = 1'b0;       // pc into stack
                end
                OP_POP_PC: begin
                    oe         = 1'b1;
                    a_mux_sel  = 2'b10;      // 0
                    b_mux_sel  = 2'b01;      // top of stack
                    pop        = 1'b1;
                end
                default: ;                   // unsupported opcode -> d_out = 0
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Microcode arithmetic: aux register, operand muxes, full adder
    // ------------------------------------------------------------------
    logic [3:0] aux_q, aux_d, aux_mux_out_sel;
    logic       aux_sel, aux_en;
    logic [3:0] a_mux_out, b_mux_out, sum;
    logic [4:0] add_full;

    // aux_reg_mux: select = rsel & ~r_en ; 1 -> adder sum, 0 -> d_in
    assign aux_sel = rsel & ~r_en;
    assign aux_d   = aux_sel ? sum : d_in;
    // aux_reg enable = rce | ~r_en
    assign aux_en  = rce | ~r_en;

    always_ff @(posedge clk) begin
        if (aux_en) aux_q <= aux_d;
    end

    // a_mux
    always_comb begin
        case (a_mux_sel)
            2'b00:   a_mux_out = d_in;
            2'b01:   a_mux_out = aux_q;
            default: a_mux_out = 4'b0000;
        endcase
    end

    // b_mux
    logic [3:0] pc_q;
    logic [3:0] stack_top;

    always_comb begin
        case (b_mux_sel)
            2'b00:   b_mux_out = pc_q;
            2'b01:   b_mux_out = stack_top;
            2'b10:   b_mux_out = 4'b0000;
            default: b_mux_out = aux_q;
        endcase
    end

    // 4-bit ripple-carry adder with cen-gated carry-in
    assign add_full = {1'b0, a_mux_out} + {1'b0, b_mux_out} + {4'b0000, (cen & c_n_in)};
    assign sum      = add_full[3:0];
    assign c_n_out  = add_full[4];

    // Output path: oe (internal) qualified by ACTIVE LOW oen
    logic out_en;
    assign out_en = oe & ~oen;
    assign d_out  = out_en ? sum : 4'b0000;

    // ------------------------------------------------------------------
    // Program counter: pc_mux -> pc_incrementer -> pc_reg
    // ------------------------------------------------------------------
    logic [3:0] pc_mux_out, pc_inc_out;

    assign pc_mux_out = pc_mux_sel ? sum : pc_q;
    assign {c_inc_out, pc_inc_out} = {1'b0, pc_mux_out} + {4'b0000, (inc & c_inc_in)};

    always_ff @(posedge clk) begin
        pc_q <= pc_inc_out;
    end

    // ------------------------------------------------------------------
    // LIFO stack: stack_pointer, stack_ram, stack_data_mux
    // ------------------------------------------------------------------
    logic [4:0] sp_q;
    logic [3:0] stack_mem [0:15];
    logic [3:0] stack_data_mux_out;

    assign full  = (sp_q == 5'd16);
    assign empty = (sp_q == 5'd0);

    assign stack_data_mux_out = src_sel ? d_in : pc_q;

    // Top of stack is the location below the pointer
    assign stack_top = stack_mem[sp_q[3:0] - 4'd1];

    wire do_push = push & ~full;
    wire do_pop  = pop  & ~empty;

    always_ff @(posedge clk) begin
        if (rst) begin
            sp_q <= 5'd0;
        end else if (do_push) begin
            sp_q <= sp_q + 5'd1;
        end else if (do_pop) begin
            sp_q <= sp_q - 5'd1;
        end

        if (stack_we && !full) begin
            stack_mem[sp_q[3:0]] <= stack_data_mux_out;
        end
    end

endmodule
