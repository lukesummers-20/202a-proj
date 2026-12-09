module adder_8bit (
    input  wire [7:0] a,
    input  wire [7:0] b,
    input  wire       cin,
    output wire [7:0] sum,
    output wire       cout
);

    // Internal carry chain between bit-level full adders
    wire [8:0] c;

    assign c[0] = cin;

    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : full_adder_chain
            // Full adder logic for bit i
            wire p;
            wire g;
            wire t1;
            wire t2;

            assign p     = a[i] ^ b[i];        // propagate
            assign g     = a[i] & b[i];        // generate
            assign sum[i] = p ^ c[i];          // sum bit
            assign t1    = p & c[i];
            assign t2    = g;
            assign c[i+1] = t1 | t2;           // carry out
        end
    endgenerate

    assign cout = c[8];

endmodule
