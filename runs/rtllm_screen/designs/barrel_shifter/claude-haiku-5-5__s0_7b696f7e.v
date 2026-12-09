module mux2X1 (
    input  wire a,    // selected when sel = 0
    input  wire b,    // selected when sel = 1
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
    wire [7:0] s4;   // result after shift-by-4 stage
    wire [7:0] s2;   // result after shift-by-2 stage
    wire       gnd;  // zero fill

    assign gnd = 1'b0;

    // Stage 1: shift right by 4 when ctrl[2] is high
    mux2X1 m4_0 (.a(in[0]), .b(in[4]), .sel(ctrl[2]), .y(s4[0]));
    mux2X1 m4_1 (.a(in[1]), .b(in[5]), .sel(ctrl[2]), .y(s4[1]));
    mux2X1 m4_2 (.a(in[2]), .b(in[6]), .sel(ctrl[2]), .y(s4[2]));
    mux2X1 m4_3 (.a(in[3]), .b(in[7]), .sel(ctrl[2]), .y(s4[3]));
    mux2X1 m4_4 (.a(in[4]), .b(gnd),   .sel(ctrl[2]), .y(s4[4]));
    mux2X1 m4_5 (.a(in[5]), .b(gnd),   .sel(ctrl[2]), .y(s4[5]));
    mux2X1 m4_6 (.a(in[6]), .b(gnd),   .sel(ctrl[2]), .y(s4[6]));
    mux2X1 m4_7 (.a(in[7]), .b(gnd),   .sel(ctrl[2]), .y(s4[7]));

    // Stage 2: shift right by 2 when ctrl[1] is high
    mux2X1 m2_0 (.a(s4[0]), .b(s4[2]), .sel(ctrl[1]), .y(s2[0]));
    mux2X1 m2_1 (.a(s4[1]), .b(s4[3]), .sel(ctrl[1]), .y(s2[1]));
    mux2X1 m2_2 (.a(s4[2]), .b(s4[4]), .sel(ctrl[1]), .y(s2[2]));
    mux2X1 m2_3 (.a(s4[3]), .b(s4[5]), .sel(ctrl[1]), .y(s2[3]));
    mux2X1 m2_4 (.a(s4[4]), .b(s4[6]), .sel(ctrl[1]), .y(s2[4]));
    mux2X1 m2_5 (.a(s4[5]), .b(s4[7]), .sel(ctrl[1]), .y(s2[5]));
    mux2X1 m2_6 (.a(s4[6]), .b(gnd),   .sel(ctrl[1]), .y(s2[6]));
    mux2X1 m2_7 (.a(s4[7]), .b(gnd),   .sel(ctrl[1]), .y(s2[7]));

    // Stage 3: shift right by 1 when ctrl[0] is high
    mux2X1 m1_0 (.a(s2[0]), .b(s2[1]), .sel(ctrl[0]), .y(out[0]));
    mux2X1 m1_1 (.a(s2[1]), .b(s2[2]), .sel(ctrl[0]), .y(out[1]));
    mux2X1 m1_2 (.a(s2[2]), .b(s2[3]), .sel(ctrl[0]), .y(out[2]));
    mux2X1 m1_3 (.a(s2[3]), .b(s2[4]), .sel(ctrl[0]), .y(out[3]));
    mux2X1 m1_4 (.a(s2[4]), .b(s2[5]), .sel(ctrl[0]), .y(out[4]));
    mux2X1 m1_5 (.a(s2[5]), .b(s2[6]), .sel(ctrl[0]), .y(out[5]));
    mux2X1 m1_6 (.a(s2[6]), .b(s2[7]), .sel(ctrl[0]), .y(out[6]));
    mux2X1 m1_7 (.a(s2[7]), .b(gnd),   .sel(ctrl[0]), .y(out[7]));

endmodule
