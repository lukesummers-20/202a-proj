module alu (
    input  [31:0] a,
    input  [31:0] b,
    input  [5:0]  aluc,
    output [31:0] r,
    output        zero,
    output        carry,
    output        negative,
    output        overflow,
    output        flag
);

    parameter ADD  = 6'b100000;
    parameter ADDU = 6'b100001;
    parameter SUB  = 6'b100010;
    parameter SUBU = 6'b100011;
    parameter AND  = 6'b100100;
    parameter OR   = 6'b100101;
    parameter XOR  = 6'b100110;
    parameter NOR  = 6'b100111;
    parameter SLT  = 6'b101010;
    parameter SLTU = 6'b101011;
    parameter SLL  = 6'b000000;
    parameter SRL  = 6'b000010;
    parameter SRA  = 6'b000011;
    parameter SLLV = 6'b000100;
    parameter SRLV = 6'b000110;
    parameter SRAV = 6'b000111;
    parameter LUI  = 6'b001111;

    // Signed views of the operands
    wire signed [31:0] sa = a;
    wire signed [31:0] sb = b;

    // 33-bit arithmetic for carry/borrow detection
    wire [32:0] add_ext = {1'b0, a} + {1'b0, b};
    wire [32:0] sub_ext = {1'b0, a} - {1'b0, b};

    // Shift amount (MIPS uses the low 5 bits)
    wire [4:0] shamt = a[4:0];

    reg [31:0] res;
    reg        c_out;
    reg        ovf;
    reg        flag_r;

    always @(*) begin
        res    = 32'bz;
        c_out  = 1'b0;
        ovf    = 1'b0;
        flag_r = 1'b0;

        case (aluc)
            ADD: begin
                res   = add_ext[31:0];
                c_out = add_ext[32];
                ovf   = (a[31] == b[31]) && (res[31] != a[31]);
            end
            ADDU: begin
                res   = add_ext[31:0];
                c_out = add_ext[32];
            end
            SUB: begin
                res   = sub_ext[31:0];
                c_out = sub_ext[32];              // borrow out
                ovf   = (a[31] != b[31]) && (res[31] != a[31]);
            end
            SUBU: begin
                res   = sub_ext[31:0];
                c_out = sub_ext[32];              // borrow out
            end
            AND: res = a & b;
            OR:  res = a | b;
            XOR: res = a ^ b;
            NOR: res = ~(a | b);
            SLT: begin
                flag_r = (sa < sb) ? 1'b1 : 1'b0;
                res    = {31'b0, flag_r};
            end
            SLTU: begin
                flag_r = (a < b) ? 1'b1 : 1'b0;
                res    = {31'b0, flag_r};
            end
            SLL: res = b << shamt;
            SRL: res = b >> shamt;
            SRA: res = $unsigned(sb >>> shamt);
            SLLV: res = b << shamt;
            SRLV: res = b >> shamt;
            SRAV: res = $unsigned(sb >>> shamt);
            LUI: res = {a[15:0], 16'b0};
            default: res = 32'bz;
        endcase
    end

    assign r        = res;
    assign zero     = (res === 32'b0);
    assign negative = res[31];
    assign carry    = c_out;
    assign overflow = ovf;
    assign flag     = ((aluc == SLT) || (aluc == SLTU)) ? flag_r : 1'bz;

endmodule
