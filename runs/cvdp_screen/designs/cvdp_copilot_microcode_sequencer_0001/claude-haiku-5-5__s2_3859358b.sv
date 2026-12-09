// microcode_sequencer.sv
// Microcode sequencer: 5-bit opcode decoder, 4-bit arithmetic/address datapath,
// 16-entry LIFO stack with pointer, and 4-bit program counter.
// Datapath and control are implemented in one module for compactness.

module microcode_sequencer (
    input  logic       clk,
    input  logic       c_n_in,     // carry-in to ripple adder (gated by cen)
    input  logic       c_inc_in,   // carry-in to PC incrementer (gated by inc)
    input  logic       r_en,       // ACTIVE LOW aux register enable
    input  logic       cc,         // ACTIVE LOW condition code (decode when low)
    input  logic       ien,        // ACTIVE LOW instruction enable
    input  logic [3:0] d_in,       // data bus input
    input  logic [4:0] instr_in,   // 5-bit opcode
    input  logic       oen,        // ACTIVE LOW output enable
    output logic [3:0] d_out,      // 4-bit address output
    output logic       c_n_out,    // adder carry out
    output logic       c_inc_out,  // PC incrementer carry out
    output logic       full,       // LIFO full (pointer == 16)
    output logic       empty       // LIFO empty (pointer == 0)
);

    // ------------------------------------------------------------------
    // Opcodes
    // ------------------------------------------------------------------
    localparam logic [4:0] OP_PRST   = 5'b00000; // Program ReSeT
    localparam logic [4:0] OP_FPC    = 5'b00001; // Fetch PC
    localparam logic [4:0] OP_FR     = 5'b00010; // Fetch R (aux register)
    localparam logic [4:0] OP_FD     = 5'b00011; // Fetch D (d_in)
    localparam logic [4:0] OP_FRD    = 5'b00100; // Fetch R + D
    localparam logic [4:0] OP_PUSHPC = 5'b01011; // Push PC
    localparam logic [4:0] OP_POPPC  = 5'b01110; // Pop PC

    // ------------------------------------------------------------------
    // Instruction decoder (combinational)
    // ------------------------------------------------------------------
    logic       dec_en;
    logic       rst;
    logic       push;
    logic       pop;
    logic       stack_we;
    logic       cen;
    logic       inc;
    logic       rsel;
    logic [1:0] a_sel;   // 00:d_in  01:aux  10:0
    logic [1:0] b_sel;   // 00:pc    01:stack 10:0  11:aux
    logic       prst;

    assign dec_en = ~ien & ~cc;

    always_comb begin
        rst      = 1'b0;
        push     = 1'b0;
        pop      = 1'b0;
        stack_we = 1'b0;
        cen      = 1'b0;
        inc      = 1'b0;
        rsel     = 1'b0;
        prst     = 1'b0;
        a_sel    = 2'b10;
        b_sel    = 2'b10;

        if (dec_en) begin
            case (instr_in)
                OP_PRST: begin
                    rst  = 1'b1;
                    prst = 1'b1;
                end
                OP_FPC: begin
                    a_sel = 2'b10;
                    b_sel = 2'b00;
                    inc   = 1'b1;
                end
                OP_FR: begin
                    a_sel = 2'b01;
                    b_sel = 2'b10;
                    inc   = 1'b1;
                end
                OP_FD: begin
                    a_sel = 2'b00;
                    b_sel = 2'b10;
                    inc   = 1'b1;
                end
                OP_FRD: begin
                    a_sel = 2'b00;
                    b_sel = 2'b11;
                    cen   = 1'b1;
                    rsel  = 1'b1;
                    inc   = 1'b1;
                end
                OP_PUSHPC: begin
                    a_sel    = 2'b10;
                    b_sel    = 2'b00;
                    push     = 1'b1;
                    stack_we = 1'b1;
                    inc      = 1'b1;
                end
                OP_POPPC: begin
                    a_sel = 2'b10;
                    b_sel = 2'b01;
                    pop   = 1'b1;
                    inc   = 1'b1;
                end
                default: begin
                    // Unsupported opcode: output zero, no state change
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Auxiliary register (R) with input mux
    // ------------------------------------------------------------------
    logic [3:0] aux_reg;
    logic [3:0] sum;
    logic [3:0] aux_mux_out;

    assign aux_mux_out = rsel ? sum : d_in;

    always_ff @(posedge clk) begin
        if (!r_en)
            aux_reg <= aux_mux_out;
    end

    // ------------------------------------------------------------------
    // Program counter: register + incrementer + reset load
    // ------------------------------------------------------------------
    logic [3:0] pc_reg;
    logic [4:0] pc_inc_sum;

    assign pc_inc_sum = {1'b0, pc_reg} + {4'b0, (inc & c_inc_in)};
    assign c_inc_out  = pc_inc_sum[4];

    always_ff @(posedge clk) begin
        if (rst)
            pc_reg <= {3'b000, c_inc_in};
        else if (inc)
            pc_reg <= pc_inc_sum[3:0];
    end

    // ------------------------------------------------------------------
    // LIFO stack: pointer + RAM
    // ------------------------------------------------------------------
    logic [4:0] sp;
    logic [3:0] stack_ram [0:15];
    logic [3:0] stack_top;

    assign full  = (sp == 5'd16);
    assign empty = (sp == 5'd0);

    // Top of stack is the location below the pointer
    assign stack_top = stack_ram[sp[3:0] - 4'd1];

    always_ff @(posedge clk) begin
        if (rst) begin
            sp <= 5'd0;
        end else if (push && !full) begin
            sp <= sp + 5'd1;
        end else if (pop && !empty) begin
            sp <= sp - 5'd1;
        end
    end

    always_ff @(posedge clk) begin
        if (stack_we && push && !full)
            stack_ram[sp[3:0]] <= pc_reg;
    end

    // ------------------------------------------------------------------
    // Arithmetic: A/B muxes and ripple adder
    // ------------------------------------------------------------------
    logic [3:0] a_val;
    logic [3:0] b_val;
    logic [4:0] sum5;

    always_comb begin
        case (a_sel)
            2'b00:   a_val = d_in;
            2'b01:   a_val = aux_reg;
            default: a_val = 4'b0000;
        endcase
    end

    always_comb begin
        case (b_sel)
            2'b00:   b_val = pc_reg;
            2'b01:   b_val = stack_top;
            2'b11:   b_val = aux_reg;
            default: b_val = 4'b0000;
        endcase
    end

    assign sum5    = {1'b0, a_val} + {1'b0, b_val} + {4'b0, (cen & c_n_in)};
    assign sum     = sum5[3:0];
    assign c_n_out = sum5[4];

    // ------------------------------------------------------------------
    // Output path
    // ------------------------------------------------------------------
    always_comb begin
        if (oen)
            d_out = 4'b0000;
        else
            d_out = sum;
    end

endmodule
