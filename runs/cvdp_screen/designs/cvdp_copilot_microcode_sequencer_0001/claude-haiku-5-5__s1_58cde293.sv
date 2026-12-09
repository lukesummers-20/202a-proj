// rtl/microcode_sequencer.sv
// Microcode sequencer: instruction decoder, LIFO stack, program counter,
// and arithmetic datapath (aux register, operand muxes, 4-bit ripple adder).
// Submodule functions are implemented inline within this single module.

module microcode_sequencer (
    input  logic       clk,
    input  logic       c_n_in,     // carry-in for the ripple carry adder
    input  logic       c_inc_in,   // carry-in for the PC incrementer
    input  logic       r_en,       // ACTIVE LOW aux register enable
    input  logic       cc,         // ACTIVE LOW condition code
    input  logic       ien,        // ACTIVE LOW instruction enable
    input  logic [3:0] d_in,       // data bus input
    input  logic [4:0] instr_in,   // 5-bit opcode
    input  logic       oen,        // ACTIVE LOW output enable
    output logic [3:0] d_out,      // 4-bit address output
    output logic       c_n_out,    // adder carry out
    output logic       c_inc_out,  // PC incrementer carry out
    output logic       full,       // LIFO full
    output logic       empty       // LIFO empty
);

    // ------------------------------------------------------------------
    // Instruction decoder
    // ------------------------------------------------------------------
    logic       decode_en;
    logic       cen;
    logic       rst;
    logic       inc;
    logic       rsel;
    logic       rce;
    logic       pc_mux_sel;
    logic       push;
    logic       pop;
    logic       src_sel;
    logic       stack_we;
    logic       stack_re;
    logic       zero_out;
    logic [1:0] a_mux_sel;
    logic [1:0] b_mux_sel;

    assign decode_en = ~ien & ~cc;

    always_comb begin
        cen        = 1'b0;
        rst        = 1'b0;
        inc        = 1'b0;
        rsel       = 1'b0;
        rce        = 1'b0;
        pc_mux_sel = 1'b0;
        push       = 1'b0;
        pop        = 1'b0;
        src_sel    = 1'b1;
        stack_we   = 1'b0;
        stack_re   = 1'b0;
        zero_out   = 1'b0;
        a_mux_sel  = 2'b10;   // zero
        b_mux_sel  = 2'b10;   // zero

        if (decode_en) begin
            case (instr_in)
                5'b00000: begin // PRST
                    rst      = 1'b1;
                    zero_out = 1'b1;
                end
                5'b00001: begin // Fetch PC
                    a_mux_sel = 2'b10;
                    b_mux_sel = 2'b00;
                end
                5'b00010: begin // Fetch R
                    a_mux_sel = 2'b10;
                    b_mux_sel = 2'b11;
                end
                5'b00011: begin // Fetch D
                    a_mux_sel = 2'b00;
                    b_mux_sel = 2'b10;
                end
                5'b00100: begin // Fetch R + D
                    a_mux_sel = 2'b00;
                    b_mux_sel = 2'b11;
                    cen       = 1'b1;
                end
                5'b01011: begin // Push PC
                    push      = 1'b1;
                    stack_we  = 1'b1;
                    src_sel   = 1'b0;   // select PC
                    a_mux_sel = 2'b10;
                    b_mux_sel = 2'b00;  // PC drives D output
                end
                5'b01110: begin // Pop PC
                    pop       = 1'b1;
                    stack_re  = 1'b1;
                    a_mux_sel = 2'b10;
                    b_mux_sel = 2'b01;  // stack data drives D output
                end
                default: begin
                    // unsupported opcode: no action, D output zero
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Arithmetic: aux register, aux_reg_mux, a_mux, b_mux, full adder
    // ------------------------------------------------------------------
    logic [3:0] aux_q;
    logic [3:0] aux_d_mux;
    logic       aux_sel;
    logic       aux_en;
    logic [3:0] a_mux_out;
    logic [3:0] b_mux_out;
    logic [3:0] fa_sum;
    logic       fa_cout;

    logic [3:0] pc_q;
    logic [3:0] stack_rd;
    logic [3:0] stack_mux_out;

    assign aux_sel = rsel & ~r_en;
    assign aux_en  = rce | ~r_en;
    assign aux_d_mux = aux_sel ? fa_sum : d_in;

    always_ff @(posedge clk) begin
        if (aux_en)
            aux_q <= aux_d_mux;
    end

    always_comb begin
        case (a_mux_sel)
            2'b00:   a_mux_out = d_in;
            2'b01:   a_mux_out = aux_q;
            default: a_mux_out = 4'b0000;
        endcase
    end

    always_comb begin
        case (b_mux_sel)
            2'b00:   b_mux_out = pc_q;
            2'b01:   b_mux_out = stack_rd;
            2'b10:   b_mux_out = 4'b0000;
            default: b_mux_out = aux_q;
        endcase
    end

    assign {fa_cout, fa_sum} = {1'b0, a_mux_out} + {1'b0, b_mux_out} + {4'b0, (cen & c_n_in)};
    assign c_n_out = fa_cout;

    // ------------------------------------------------------------------
    // Program counter: pc_mux, pc_incrementer, pc_reg
    // ------------------------------------------------------------------
    logic [3:0] pc_mux_out;
    logic [4:0] pc_inc_full;
    logic [3:0] pc_inc_sum;

    assign pc_mux_out  = pc_mux_sel ? fa_sum : pc_q;
    assign pc_inc_full = {1'b0, pc_mux_out} + {4'b0, c_inc_in};
    assign pc_inc_sum  = pc_inc_full[3:0];
    assign c_inc_out   = pc_inc_full[4];

    always_ff @(posedge clk) begin
        if (rst)
            pc_q <= {3'b000, c_inc_in};
        else if (inc)
            pc_q <= pc_inc_sum;
    end

    // ------------------------------------------------------------------
    // LIFO stack: stack_pointer, stack_ram, stack_data_mux
    // ------------------------------------------------------------------
    logic [4:0] sp_q;
    logic [3:0] stack_mem [0:15];
    logic       push_ok;
    logic       pop_ok;
    logic [3:0] rd_addr;

    assign full    = (sp_q == 5'd16);
    assign empty   = (sp_q == 5'd0);
    assign push_ok = push & ~full;
    assign pop_ok  = pop & ~empty;

    // stack_data_mux: src_sel 1 -> d_in, 0 -> pc
    assign stack_mux_out = src_sel ? d_in : pc_q;

    assign rd_addr   = sp_q[3:0] - 4'd1;
    assign stack_rd  = (stack_re & ~empty) ? stack_mem[rd_addr] : 4'b0000;

    always_ff @(posedge clk) begin
        if (rst) begin
            sp_q <= 5'd0;
        end
        else if (push_ok) begin
            sp_q <= sp_q + 5'd1;
        end
        else if (pop_ok) begin
            sp_q <= sp_q - 5'd1;
        end

        if (stack_we & ~full)
            stack_mem[sp_q[3:0]] <= stack_mux_out;
    end

    // ------------------------------------------------------------------
    // Output path
    // ------------------------------------------------------------------
    assign d_out = (~oen & ~zero_out) ? fa_sum : 4'b0000;

endmodule
