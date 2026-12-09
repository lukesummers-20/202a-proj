module qam16_mapper_interpolated #(
    parameter int N         = 4,   // Number of input symbols (>= 2, multiple of 2)
    parameter int IN_WIDTH  = 4,   // Bit width of each input symbol (fixed at 4)
    parameter int OUT_WIDTH = 3    // Bit width of output components (fixed at 3)
) (
    input  logic [N*IN_WIDTH-1:0]          bits,
    output logic [(N+N/2)*OUT_WIDTH-1:0]   I,
    output logic [(N+N/2)*OUT_WIDTH-1:0]   Q
);

    // Map a 2-bit field to a QAM16 level: 00->-3, 01->-1, 10->1, 11->3
    function automatic logic signed [OUT_WIDTH-1:0] map_level(input logic [1:0] b);
        case (b)
            2'b00:   map_level = -OUT_WIDTH'(3);
            2'b01:   map_level = -OUT_WIDTH'(1);
            2'b10:   map_level =  OUT_WIDTH'(1);
            default: map_level =  OUT_WIDTH'(3);
        endcase
    endfunction

    // Mapped symbol components
    logic signed [OUT_WIDTH-1:0] sym_i [N];
    logic signed [OUT_WIDTH-1:0] sym_q [N];

    always_comb begin
        logic signed [OUT_WIDTH:0]   ext_a_i, ext_b_i, ext_a_q, ext_b_q;
        logic signed [OUT_WIDTH:0]   sum_i,   sum_q;
        logic signed [OUT_WIDTH:0]   avg_i,   avg_q;

        I = '0;
        Q = '0;

        // Step 1: map each input symbol
        for (int k = 0; k < N; k++) begin
            sym_i[k] = map_level(bits[k*IN_WIDTH + IN_WIDTH-1 -: 2]); // MSBs -> I
            sym_q[k] = map_level(bits[k*IN_WIDTH +: 2]);             // LSBs -> Q
        end

        // Step 2: arrange outputs as [mapped, interpolated, mapped] per pair
        for (int p = 0; p < N/2; p++) begin
            int a;
            int b;
            int base;
            a    = 2*p;
            b    = 2*p + 1;
            base = 3*p;

            // Sign-extend to OUT_WIDTH+1 bits before adding
            ext_a_i = {sym_i[a][OUT_WIDTH-1], sym_i[a]};
            ext_b_i = {sym_i[b][OUT_WIDTH-1], sym_i[b]};
            ext_a_q = {sym_q[a][OUT_WIDTH-1], sym_q[a]};
            ext_b_q = {sym_q[b][OUT_WIDTH-1], sym_q[b]};

            sum_i = ext_a_i + ext_b_i;
            sum_q = ext_a_q + ext_b_q;

            // Divide by 2 (arithmetic shift right); result fits in OUT_WIDTH bits
            avg_i = sum_i >>> 1;
            avg_q = sum_q >>> 1;

            I[(base+0)*OUT_WIDTH +: OUT_WIDTH] = sym_i[a];
            I[(base+1)*OUT_WIDTH +: OUT_WIDTH] = avg_i[OUT_WIDTH-1:0];
            I[(base+2)*OUT_WIDTH +: OUT_WIDTH] = sym_i[b];

            Q[(base+0)*OUT_WIDTH +: OUT_WIDTH] = sym_q[a];
            Q[(base+1)*OUT_WIDTH +: OUT_WIDTH] = avg_q[OUT_WIDTH-1:0];
            Q[(base+2)*OUT_WIDTH +: OUT_WIDTH] = sym_q[b];
        end
    end

endmodule
