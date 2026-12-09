// 8-bit combinational adder, instantiated twice to build the 16-bit adder
module adder_8bit (
    input  wire [7:0] a,
    input  wire [7:0] b,
    input  wire       cin,
    output wire [7:0] sum,
    output wire       cout
);
    assign {cout, sum} = a + b + cin;
endmodule

// 16-bit combinational adder built from two 8-bit adder instances
module adder_16bit (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire        Cin,
    output wire [15:0] y,
    output wire        Co
);
    wire c_mid;

    // Lower 8 bits: takes external carry-in
    adder_8bit u_adder_lo (
        .a   (a[7:0]),
        .b   (b[7:0]),
        .cin (Cin),
        .sum (y[7:0]),
        .cout(c_mid)
    );

    // Upper 8 bits: takes carry from lower stage
    adder_8bit u_adder_hi (
        .a   (a[15:8]),
        .b   (b[15:8]),
        .cin (c_mid),
        .sum (y[15:8]),
        .cout(Co)
    );
endmodule
