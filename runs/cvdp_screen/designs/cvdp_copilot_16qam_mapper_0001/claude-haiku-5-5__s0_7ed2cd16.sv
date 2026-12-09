// rtl/16qam_mapper.sv
// QAM16 mapper with interpolation (purely combinational)
//
// Each IN_WIDTH-bit input symbol is split into:
//   - MSBs [IN_WIDTH-1 : IN_WIDTH-2] -> I (real) level
//   - LSBs [1 : 0]                   -> Q (imag) level
// Level mapping: 00->-3, 01->-1, 10->+1, 11->+3
//
// Symbols are processed in consecutive pairs (s[2p], s[2p+1]). For each pair
// the output sequence is: mapped(s[2p]), interpolated(s[2p], s[2p+1]), mapped(s[2p+1]).
// Interpolation is the arithmetic mean (a+b)/2, computed with one extra bit
// (OUT_WIDTH+1) for the sum before the arithmetic right shift.

module qam16_mapper_interpolated #(
    parameter int N         = 4,   // number of input symbols (even, >= 2)
    parameter int IN_WIDTH  = 4,   // bits per input symbol (fixed at 4)
    parameter int OUT_WIDTH = 3    // bits per output component (fixed at 3)
) (
    input  logic [N*IN_WIDTH-1:0]         bits,
    output logic [(N + N/2)*OUT_WIDTH-1:0] I,
    output logic [(N + N/2)*OUT_WIDTH-1:0] Q
);

    // Map a 2-bit field to a signed QAM16 level
    function automatic logic signed [OUT_WIDTH-1:0] level_map(input logic [1:0] b);
        case (b)
            2'b00:   level_map = -3;
            2'b01:   level_map = -1;
            2'b10:   level_map =  1;
            default: level_map =  3; // 2'b11
        endcase
    endfunction

    // Arithmetic mean of two signed OUT_WIDTH values, using an extra bit for the sum
    function automatic logic signed [OUT_WIDTH-1:0] interp_mean(
        input logic signed [OUT_WIDTH-1:0] a,
        input logic signed [OUT_WIDTH-1:0] b
    );
        logic signed [OUT_WIDTH:0] sum;
        logic signed [OUT_WIDTH:0] half;
        begin
            sum  = $signed({a[OUT_WIDTH-1], a}) + $signed({b[OUT_WIDTH-1], b});
            half = sum >>> 1;
            interp_mean = half[OUT_WIDTH-1:0];
        end
    endfunction

    logic signed [OUT_WIDTH-1:0] map_i [N];
    logic signed [OUT_WIDTH-1:0] map_q [N];

    always_comb begin
        // Step 1: map each input symbol to I and Q levels
        for (int s = 0; s < N; s++) begin
            map_i[s] = level_map(bits[s*IN_WIDTH + IN_WIDTH-2 +: 2]);
            map_q[s] = level_map(bits[s*IN_WIDTH +: 2]);
        end

        // Step 2: arrange output as [mapped, interpolated, mapped] per pair
        I = '0;
        Q = '0;
        for (int p = 0; p < N/2; p++) begin
            I[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = map_i[2*p];
            I[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = interp_mean(map_i[2*p], map_i[2*p+1]);
            I[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = map_i[2*p+1];

            Q[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = map_q[2*p];
            Q[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = interp_mean(map_q[2*p], map_q[2*p+1]);
            Q[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = map_q[2*p+1];
        end
    end

endmodule
