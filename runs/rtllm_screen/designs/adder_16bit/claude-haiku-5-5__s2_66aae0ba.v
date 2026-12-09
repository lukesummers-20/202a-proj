// 8-bit adder: basic building block, instantiated twice in adder_16bit
module adder_8bit (
    input  [7:0] a,
    input  [7:0] b,
    input        cin,
    output [7:0] y,
    output       cout
);
    assign {cout, y} = a + b + cin;
endmodule

// 16-bit full adder built from two cascaded 8-bit adders (ripple carry)
module adder_16bit (
    input  [15:0] a,
    input  [15:0] b,
    input         Cin,
    output [15:0] y,
    output        Co
);
    wire c8;  // carry from lower 8-bit slice into upper slice

    adder_8bit u_add_lo (
        .a   (a[7:0]),
        .b   (b[7:0]),
        .cin (Cin),
        .y   (y[7:0]),
        .cout(c8)
    );

    adder_8bit u_add_hi (
        .a   (a[15:8]),
        .b   (b[15:8]),
        .cin (c8),
        .y   (y[15:8]),
        .cout(Co)
    );
endmodule
