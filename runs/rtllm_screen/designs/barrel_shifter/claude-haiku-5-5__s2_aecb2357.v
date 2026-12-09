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
    wire [7:0] stage1; // after optional shift by 4 (ctrl[2])
    wire [7:0] stage2; // after optional shift by 2 (ctrl[1])

    genvar i;

    // Stage 1: shift right by 4 when ctrl[2] is high, zero-fill upper 4 bits
    generate
        for (i = 0; i < 8; i = i + 1) begin : g_stage1
            if (i < 4) begin : g_pass
                mux2X1 u_mux (
                    .a  (in[i]),
                    .b  (in[i+4]),
                    .sel(ctrl[2]),
                    .y  (stage1[i])
                );
            end else begin : g_zero
                mux2X1 u_mux (
                    .a  (in[i]),
                    .b  (1'b0),
                    .sel(ctrl[2]),
                    .y  (stage1[i])
                );
            end
        end
    endgenerate

    // Stage 2: shift right by 2 when ctrl[1] is high, zero-fill upper 2 bits
    generate
        for (i = 0; i < 8; i = i + 1) begin : g_stage2
            if (i < 6) begin : g_pass
                mux2X1 u_mux (
                    .a  (stage1[i]),
                    .b  (stage1[i+2]),
                    .sel(ctrl[1]),
                    .y  (stage2[i])
                );
            end else begin : g_zero
                mux2X1 u_mux (
                    .a  (stage1[i]),
                    .b  (1'b0),
                    .sel(ctrl[1]),
                    .y  (stage2[i])
                );
            end
        end
    endgenerate

    // Stage 3: shift right by 1 when ctrl[0] is high, zero-fill MSB
    generate
        for (i = 0; i < 8; i = i + 1) begin : g_stage3
            if (i < 7) begin : g_pass
                mux2X1 u_mux (
                    .a  (stage2[i]),
                    .b  (stage2[i+1]),
                    .sel(ctrl[0]),
                    .y  (out[i])
                );
            end else begin : g_zero
                mux2X1 u_mux (
                    .a  (stage2[i]),
                    .b  (1'b0),
                    .sel(ctrl[0]),
                    .y  (out[i])
                );
            end
        end
    endgenerate

endmodule
