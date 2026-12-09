module mux2X1 (
    input  a,
    input  b,
    input  sel,
    output y
);
    assign y = sel ? b : a;
endmodule

module barrel_shifter (
    input  [7:0] in,
    input  [2:0] ctrl,
    output [7:0] out
);
    wire [7:0] stage4_out;
    wire [7:0] stage2_out;

    genvar i;

    // Stage 1: shift right by 4 when ctrl[2] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_stage4
            if (i + 4 < 8) begin : gen_src
                mux2X1 u_mux (
                    .a  (in[i]),
                    .b  (in[i+4]),
                    .sel(ctrl[2]),
                    .y  (stage4_out[i])
                );
            end else begin : gen_zero
                mux2X1 u_mux (
                    .a  (in[i]),
                    .b  (1'b0),
                    .sel(ctrl[2]),
                    .y  (stage4_out[i])
                );
            end
        end
    endgenerate

    // Stage 2: shift right by 2 when ctrl[1] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_stage2
            if (i + 2 < 8) begin : gen_src
                mux2X1 u_mux (
                    .a  (stage4_out[i]),
                    .b  (stage4_out[i+2]),
                    .sel(ctrl[1]),
                    .y  (stage2_out[i])
                );
            end else begin : gen_zero
                mux2X1 u_mux (
                    .a  (stage4_out[i]),
                    .b  (1'b0),
                    .sel(ctrl[1]),
                    .y  (stage2_out[i])
                );
            end
        end
    endgenerate

    // Stage 3: shift right by 1 when ctrl[0] is high
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_stage1
            if (i + 1 < 8) begin : gen_src
                mux2X1 u_mux (
                    .a  (stage2_out[i]),
                    .b  (stage2_out[i+1]),
                    .sel(ctrl[0]),
                    .y  (out[i])
                );
            end else begin : gen_zero
                mux2X1 u_mux (
                    .a  (stage2_out[i]),
                    .b  (1'b0),
                    .sel(ctrl[0]),
                    .y  (out[i])
                );
            end
        end
    endgenerate

endmodule
