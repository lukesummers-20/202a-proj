// ============================================================================
// Module: microcode_sequencer
// Description: Microcode sequencer with instruction decoder, program counter,
//              16-location LIFO stack, auxiliary register, 4-bit adder with
//              operand muxes, and output control. Decoded opcodes drive the
//              4-bit control store address on d_out.
// ============================================================================
module microcode_sequencer (
    input  logic        clk,
    input  logic        c_n_in,     // Carry-in for ripple carry adder
    input  logic        c_inc_in,   // Carry-in for PC incrementer
    input  logic        r_en,       // ACTIVE LOW auxiliary register enable
    input  logic        cc,         // Condition code (generally LOW)
    input  logic        ien,        // ACTIVE LOW instruction enable
    input  logic [3:0]  d_in,       // Data bus input
    input  logic [4:0]  instr_in,   // 5-bit opcode
    input  logic        oen,        // ACTIVE LOW output enable
    output logic [3:0]  d_out,      // 4-bit control store address
    output logic        c_n_out,    // Adder carry-out (HIGH = carry)
    output logic        c_inc_out,  // PC incrementer carry-out (HIGH = carry)
    output logic        full,       // LIFO stack full
    output logic        empty       // LIFO stack empty
);

    // ------------------------------------------------------------------------
    // Opcode definitions
    // ------------------------------------------------------------------------
    localparam logic [4:0] OP_PRST    = 5'b00000;
    localparam logic [4:0] OP_FETCH_PC = 5'b00001;
    localparam logic [4:0] OP_FETCH_R = 5'b00010;
    localparam logic [4:0] OP_FETCH_D = 5'b00011;
    localparam logic [4:0] OP_FETCH_RD = 5'b00100;
    localparam logic [4:0] OP_PUSH_PC = 5'b01011;
    localparam logic [4:0] OP_POP_PC  = 5'b01110;

    // ------------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------------
    logic        valid;
    logic [1:0]  a_sel;
    logic [1:0]  b_sel;
    logic        cen;
    logic        is_prst;
    logic        is_push;
    logic        is_pop;

    logic [3:0]  pc;
    logic [3:0]  pc_inc;
    logic [4:0]  pc_inc_res;

    logic [3:0]  aux;
    logic [4:0]  sp;
    logic [3:0]  mem [0:15];
    logic [3:0]  stack_top;

    logic [3:0]  a_mux_out;
    logic [3:0]  b_mux_out;
    logic        cin;
    logic [4:0]  add_res;
    logic [3:0]  sum;

    // ------------------------------------------------------------------------
    // Initial state (no reset port is defined in the interface)
    // ------------------------------------------------------------------------
    initial begin
        pc  = 4'd0;
        aux = 4'd0;
        sp  = 5'd0;
    end

    // ------------------------------------------------------------------------
    // Instruction enable: decoding is active when ien is LOW and cc is LOW
    // ------------------------------------------------------------------------
    assign valid = ~ien & ~cc;

    // ------------------------------------------------------------------------
    // Instruction decoder (combinational)
    //   a_sel : 2'b00 = d_in, 2'b01 = aux, 2'b10 = 0
    //   b_sel : 2'b00 = pc,   2'b01 = stack top, 2'b10 = 0, 2'b11 = aux
    // ------------------------------------------------------------------------
    always_comb begin
        a_sel   = 2'b10;
        b_sel   = 2'b10;
        cen     = 1'b0;
        is_prst = 1'b0;
        is_push = 1'b0;
        is_pop  = 1'b0;

        if (valid) begin
            case (instr_in)
                OP_PRST: begin
                    is_prst = 1'b1;
                end
                OP_FETCH_PC: begin
                    b_sel = 2'b00;
                end
                OP_FETCH_R: begin
                    b_sel = 2'b11;
                end
                OP_FETCH_D: begin
                    a_sel = 2'b00;
                end
                OP_FETCH_RD: begin
                    a_sel = 2'b00;
                    b_sel = 2'b11;
                    cen   = 1'b1;
                end
                OP_PUSH_PC: begin
                    is_push = 1'b1;
                    b_sel   = 2'b00;
                end
                OP_POP_PC: begin
                    is_pop = 1'b1;
                    b_sel  = 2'b01;
                end
                default: begin
                    a_sel = 2'b10;
                    b_sel = 2'b10;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Stack status
    // ------------------------------------------------------------------------
    assign full  = (sp == 5'd16);
    assign empty = (sp == 5'd0);

    // Top of stack (combinational read of location sp-1)
    always_comb begin
        if (sp == 5'd0)
            stack_top = 4'd0;
        else
            stack_top = mem[sp[3:0] - 4'd1];
    end

    // ------------------------------------------------------------------------
    // Operand multiplexers for the adder
    // ------------------------------------------------------------------------
    always_comb begin
        case (a_sel)
            2'b00:   a_mux_out = d_in;
            2'b01:   a_mux_out = aux;
            default: a_mux_out = 4'd0;
        endcase
    end

    always_comb begin
        case (b_sel)
            2'b00:   b_mux_out = pc;
            2'b01:   b_mux_out = stack_top;
            2'b11:   b_mux_out = aux;
            default: b_mux_out = 4'd0;
        endcase
    end

    // ------------------------------------------------------------------------
    // 4-bit ripple-carry adder with gated carry-in
    // ------------------------------------------------------------------------
    assign cin     = c_n_in & cen;
    assign add_res = {1'b0, a_mux_out} + {1'b0, b_mux_out} + {4'b0, cin};
    assign sum     = add_res[3:0];
    assign c_n_out = add_res[4];

    // ------------------------------------------------------------------------
    // Output path: control store address
    // ------------------------------------------------------------------------
    assign d_out = (valid && !oen) ? sum : 4'd0;

    // ------------------------------------------------------------------------
    // Program counter incrementer
    // ------------------------------------------------------------------------
    assign pc_inc_res = {1'b0, pc} + {4'b0, c_inc_in};
    assign pc_inc     = pc_inc_res[3:0];
    assign c_inc_out  = pc_inc_res[4];

    // ------------------------------------------------------------------------
    // Sequential logic: program counter
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (valid && is_prst)
            pc <= {3'b000, c_inc_in};
        else if (valid && c_inc_in)
            pc <= pc_inc;
    end

    // ------------------------------------------------------------------------
    // Sequential logic: auxiliary register (loads sum when r_en is LOW)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!r_en)
            aux <= sum;
    end

    // ------------------------------------------------------------------------
    // Sequential logic: stack pointer and stack RAM
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (valid && is_prst) begin
            sp <= 5'd0;
        end
        else if (valid && is_push && !full) begin
            mem[sp[3:0]] <= pc;
            sp           <= sp + 5'd1;
        end
        else if (valid && is_pop && !empty) begin
            sp <= sp - 5'd1;
        end
    end

endmodule
