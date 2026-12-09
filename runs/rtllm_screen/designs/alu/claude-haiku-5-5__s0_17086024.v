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

    reg [31:0] res;
    reg        c;
    reg        ov;
    reg        fl;

    // 33-bit arithmetic for carry/borrow detection
    wire [32:0] sum_ext  = {1'b0, a} + {1'b0, b};
    wire [32:0] diff_ext = {1'b0, a} - {1'b0, b};

    always @(*) begin
        c   = 1'b0;
        ov  = 1'b0;
        fl  = 1'bz;
        res = 32'b0;

        case (aluc)
            ADD: begin
                {c, res} = sum_ext;
                ov = (a[31] == b[31]) && (res[31] != a[31]);
            end

            ADDU: begin
                {c, res} = sum_ext;
            end

            SUB: begin
                res = diff_ext[31:0];
                c   = diff_ext[32];           // borrow
                ov  = (a[31] != b[31]) && (res[31] != a[31]);
            end

            SUBU: begin
                res = diff_ext[31:0];
                c   = diff_ext[32];           // borrow
            end

            AND: res = a & b;
            OR:  res = a | b;
            XOR: res = a ^ b;
            NOR: res = ~(a | b);

            SLT: begin
                fl  = ($signed(a) < $signed(b)) ? 1'b1 : 1'b0;
                res = {31'b0, fl};
            end

            SLTU: begin
                fl  = (a < b) ? 1'b1 : 1'b0;
                res = {31'b0, fl};
            end

            // Constant shifts: shift amount taken from a[4:0]
            SLL: res = b << a[4:0];
            SRL: res = b >> a[4:0];
            SRA: res = $signed(b) >>> a[4:0];

            // Variable shifts: shift amount taken from a[4:0]
            SLLV: res = b << a[4:0];
            SRLV: res = b >> a[4:0];
            SRAV: res = $signed(b) >>> a[4:0];

            LUI: res = {a[15:0], 16'b0};

            default: res = 32'bz;
        endcase
    end

    assign r        = res;
    assign zero     = (res == 32'b0);
    assign carry    = c;
    assign negative = res[31];
    assign overflow = ov;
    assign flag     = fl;

endmodule
