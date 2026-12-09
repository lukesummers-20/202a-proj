module alu (
    input  [31:0] a,
    input  [31:0] b,
    input  [5:0]  aluc,
    output reg [31:0] r,
    output        zero,
    output reg    carry,
    output        negative,
    output reg    overflow,
    output reg    flag
);

    // Operation codes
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

    // Extended-width arithmetic for carry/borrow detection
    wire [32:0] add_ext = {1'b0, a} + {1'b0, b};
    wire [32:0] sub_ext = {1'b0, a} - {1'b0, b};

    always @(*) begin
        // Defaults
        r        = 32'b0;
        carry    = 1'b0;
        overflow = 1'b0;
        flag     = 1'bz;

        case (aluc)
            ADD: begin
                r        = add_ext[31:0];
                carry    = add_ext[32];
                // signed overflow: operands same sign, result sign differs
                overflow = (a[31] == b[31]) && (r[31] != a[31]);
            end

            ADDU: begin
                r        = add_ext[31:0];
                carry    = add_ext[32];
                overflow = 1'b0;
            end

            SUB: begin
                r        = sub_ext[31:0];
                carry    = sub_ext[32];          // borrow
                // signed overflow: operand signs differ, result sign differs from a
                overflow = (a[31] != b[31]) && (r[31] != a[31]);
            end

            SUBU: begin
                r        = sub_ext[31:0];
                carry    = sub_ext[32];          // borrow
                overflow = 1'b0;
            end

            AND:  r = a & b;
            OR:   r = a | b;
            XOR:  r = a ^ b;
            NOR:  r = ~(a | b);

            SLT: begin
                flag = ($signed(a) < $signed(b)) ? 1'b1 : 1'b0;
                r    = {31'b0, flag};
            end

            SLTU: begin
                flag = (a < b) ? 1'b1 : 1'b0;
                r    = {31'b0, flag};
            end

            // Shifts by constant amount a[4:0] (value taken from b)
            SLL:  r = b << a[4:0];
            SRL:  r = b >> a[4:0];
            SRA:  r = $signed(b) >>> a[4:0];

            // Variable shifts, shift amount from a[4:0]
            SLLV: r = b << a[4:0];
            SRLV: r = b >> a[4:0];
            SRAV: r = $signed(b) >>> a[4:0];

            // Load upper immediate: lower 16 bits of a shifted to upper half
            LUI:  r = {a[15:0], 16'b0};

            default: r = 32'bz;
        endcase
    end

    assign zero     = (r == 32'b0);
    assign negative = r[31];

endmodule
