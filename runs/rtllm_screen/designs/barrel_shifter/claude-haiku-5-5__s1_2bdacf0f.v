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
    wire [7:0] s1; // after optional shift by 4
    wire [7:0] s2; // after optional shift by 2

    genvar i;

    // Stage 1: shift right by 4 when ctrl[2] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage4
            if (i < 4) begin : src_in
                mux2X1 m4 (.a(in[i]), .b(in[i+4]), .sel(ctrl[2]), .y(s1[i]));
            end else begin : zero_fill
                mux2X1 m4 (.a(in[i]), .b(1'b0), .sel(ctrl[2]), .y(s1[i]));
            end
        end
    endgenerate

    // Stage 2: shift right by 2 when ctrl[1] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage2
            if (i < 6) begin : src_in
                mux2X1 m2 (.a(s1[i]), .b(s1[i+2]), .sel(ctrl[1]), .y(s2[i]));
            end else begin : zero_fill
                mux2X1 m2 (.a(s1[i]), .b(1'b0), .sel(ctrl[1]), .y(s2[i]));
            end
        end
    endgenerate

    // Stage 3: shift right by 1 when ctrl[0] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : stage1
            if (i < 7) begin : src_in
                mux2X1 m1 (.a(s2[i]), .b(s2[i+1]), .sel(ctrl[0]), .y(out[i]));
            end else begin : zero_fill
                mux2X1 m1 (.a(s2[i]), .b(1'b0), .sel(ctrl[0]), .y(out[i]));
            end
        end
    endgenerate

endmodule
