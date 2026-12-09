module adder_8bit (
    input  wire [7:0] a,
    input  wire [7:0] b,
    input  wire       cin,
    output wire [7:0] s,
    output wire       cout
);
    wire [8:0] sum_full;
    assign sum_full = {1'b0, a} + {1'b0, b} + {8'b0, cin};
    assign s    = sum_full[7:0];
    assign cout = sum_full[8];
endmodule

module adder_16bit (
    input  wire [15:0] a,
    input  wire [15:0] b,
    input  wire        Cin,
    output wire [15:0] y,
    output wire        Co
);
    wire c_mid;

    adder_8bit u_add_lo (
        .a    (a[7:0]),
        .b    (b[7:0]),
        .cin  (Cin),
        .s    (y[7:0]),
        .cout (c_mid)
    );

    adder_8bit u_add_hi (
        .a    (a[15:8]),
        .b    (b[15:8]),
        .cin  (c_mid),
        .s    (y[15:8]),
        .cout (Co)
    );
endmodule
