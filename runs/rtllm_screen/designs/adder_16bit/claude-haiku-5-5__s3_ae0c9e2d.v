// 8-bit adder: basic building block, instantiated twice in adder_16bit
module adder_8bit (
    input  [7:0] a,
    input  [7:0] b,
    input        cin,
    output [7:0] sum,
    output       cout
);
    assign {cout, sum} = a + b + cin;
endmodule

// 16-bit full adder built from two 8-bit adders (ripple-carry between blocks)
module adder_16bit (
    input  [15:0] a,
    input  [15:0] b,
    input         Cin,
    output [15:0] y,
    output        Co
);
    wire c_mid;

    // Lower 8 bits
    adder_8bit u_adder_lo (
        .a   (a[7:0]),
        .b   (b[7:0]),
        .cin (Cin),
        .sum (y[7:0]),
        .cout(c_mid)
    );

    // Upper 8 bits
    adder_8bit u_adder_hi (
        .a   (a[15:8]),
        .b   (b[15:8]),
        .cin (c_mid),
        .sum (y[15:8]),
        .cout(Co)
    );
endmodule
