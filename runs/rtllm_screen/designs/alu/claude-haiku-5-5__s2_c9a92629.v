module alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [5:0]  aluc,
    output wire [31:0] r,
    output wire        zero,
    output wire        carry,
    output wire        negative,
    output wire        overflow,
    output wire        flag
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

    // Signed views of the operands
    wire signed [31:0] sa = a;
    wire signed [31:0] sb = b;

    reg  [31:0] res;
    reg         cout;
    reg         ovf;
    reg         fl;
    reg         is_cmp;
    reg  [32:0] sum;
    reg  [32:0] diff;

    always @(*) begin
        res    = 32'bz;
        cout   = 1'b0;
        ovf    = 1'b0;
        fl     = 1'b0;
        is_cmp = 1'b0;
        sum    = 33'b0;
        diff   = 33'b0;

        case (aluc)
            ADD: begin
                sum  = {1'b0, a} + {1'b0, b};
                res  = sum[31:0];
                cout = sum[32];
                ovf  = (a[31] == b[31]) && (res[31] != a[31]);
            end

            ADDU: begin
                sum  = {1'b0, a} + {1'b0, b};
                res  = sum[31:0];
                cout = sum[32];
                ovf  = 1'b0;
            end

            SUB: begin
                diff = {1'b0, a} - {1'b0, b};
                res  = diff[31:0];
                cout = diff[32];                       // borrow
                ovf  = (a[31] != b[31]) && (res[31] != a[31]);
            end

            SUBU: begin
                diff = {1'b0, a} - {1'b0, b};
                res  = diff[31:0];
                cout = diff[32];                       // borrow
                ovf  = 1'b0;
            end

            AND: res = a & b;
            OR:  res = a | b;
            XOR: res = a ^ b;
            NOR: res = ~(a | b);

            SLT: begin
                is_cmp = 1'b1;
                fl     = (sa < sb) ? 1'b1 : 1'b0;
                res    = {31'b0, fl};
            end

            SLTU: begin
                is_cmp = 1'b1;
                fl     = (a < b) ? 1'b1 : 1'b0;
                res    = {31'b0, fl};
            end

            SLL:  res = b << a[4:0];
            SLLV: res = b << a[4:0];
            SRL:  res = b >> a[4:0];
            SRLV: res = b >> a[4:0];
            SRA:  res = sb >>> a[4:0];
            SRAV: res = sb >>> a[4:0];

            LUI: res = {a[15:0], 16'b0};

            default: res = 32'bz;
        endcase
    end

    assign r        = res;
    assign zero     = (res === 32'b0);
    assign negative = (res[31] === 1'b1);
    assign carry    = cout;
    assign overflow = ovf;
    assign flag     = is_cmp ? fl : 1'bz;

endmodule
