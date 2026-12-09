module mux2X1 (
    input  wire a,
    input  wire b,
    input  wire sel,
    output wire y
);
    assign y = sel ? b : a;
endmodule

module barrel_shifter (
    input  wire [7:0] in,
    input  wire [2:0] ctrl,
    output wire [7:0] out
);
    wire [7:0] s1;   // after stage 1 (shift by 4 controlled by ctrl[2])
    wire [7:0] s2;   // after stage 2 (shift by 2 controlled by ctrl[1])
    wire [7:0] t1;   // zero-filled shift-by-4 of in
    wire [7:0] t2;   // zero-filled shift-by-2 of s1
    wire [7:0] t3;   // zero-filled shift-by-1 of s2

    assign t1 = {4'b0000, in[7:4]};
    assign t2 = {2'b00,   s1[7:2]};
    assign t3 = {1'b0,    s2[7:1]};

    genvar i;

    // Stage 1: shift right by 4 when ctrl[2] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage1
            mux2X1 m1 (
                .a  (in[i]),
                .b  (t1[i]),
                .sel(ctrl[2]),
                .y  (s1[i])
            );
        end
    endgenerate

    // Stage 2: shift right by 2 when ctrl[1] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage2
            mux2X1 m2 (
                .a  (s1[i]),
                .b  (t2[i]),
                .sel(ctrl[1]),
                .y  (s2[i])
            );
        end
    endgenerate

    // Stage 3: shift right by 1 when ctrl[0] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage3
            mux2X1 m3 (
                .a  (s2[i]),
                .b  (t3[i]),
                .sel(ctrl[0]),
                .y  (out[i])
            );
        end
    endgenerate

endmodule
