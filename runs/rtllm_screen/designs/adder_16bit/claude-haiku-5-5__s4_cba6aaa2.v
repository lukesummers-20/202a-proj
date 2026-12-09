// 8-bit adder: small building block, instantiated twice in adder_16bit
module adder_8bit (
    input  [7:0] a,
    input  [7:0] b,
    input        cin,
    output [7:0] s,
    output       cout
);
    assign {cout, s} = a + b + cin;
endmodule

// 16-bit ripple-carry adder built from two 8-bit adders
module adder_16bit (
    input  [15:0] a,
    input  [15:0] b,
    input         Cin,
    output [15:0] y,
    output        Co
);
    wire c_mid;

    // Lower 8 bits: takes external carry-in
    adder_8bit u_add_lo (
        .a    (a[7:0]),
        .b    (b[7:0]),
        .cin  (Cin),
        .s    (y[7:0]),
        .cout (c_mid)
    );

    // Upper 8 bits: takes carry from lower block, produces carry-out
    adder_8bit u_add_hi (
        .a    (a[15:8]),
        .b    (b[15:8]),
        .cin  (c_mid),
        .s    (y[15:8]),
        .cout (Co)
    );
endmodule
