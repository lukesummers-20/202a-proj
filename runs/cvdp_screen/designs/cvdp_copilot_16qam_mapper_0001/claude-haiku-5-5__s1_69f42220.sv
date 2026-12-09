// File: rtl/16qam_mapper.sv
// QAM16 mapper with interpolation (purely combinational)

module qam16_mapper_interpolated #(
    parameter int N         = 4,   // Number of input symbols (>= 2, multiple of 2)
    parameter int IN_WIDTH  = 4,   // Bit width of each input symbol (fixed at 4)
    parameter int OUT_WIDTH = 3    // Bit width of each output component (fixed at 3)
) (
    input  logic [N*IN_WIDTH-1:0]           bits,
    output logic [(N + N/2)*OUT_WIDTH-1:0]  I,
    output logic [(N + N/2)*OUT_WIDTH-1:0]  Q
);

    localparam int PAIRS = N / 2;

    // Map a 2-bit Gray-style label to a QAM16 level
    //   00 -> -3, 01 -> -1, 10 -> +1, 11 -> +3
    function automatic logic signed [OUT_WIDTH-1:0] map_level (input logic [1:0] b);
        case (b)
            2'b00:   map_level = OUT_WIDTH'(-3);
            2'b01:   map_level = OUT_WIDTH'(-1);
            2'b10:   map_level = OUT_WIDTH'(1);
            2'b11:   map_level = OUT_WIDTH'(3);
            default: map_level = '0;
        endcase
    endfunction

    always_comb begin
        for (int p = 0; p < PAIRS; p++) begin : g_pair
            logic [IN_WIDTH-1:0]          s0, s1;
            logic signed [OUT_WIDTH-1:0]  i0, q0, i1, q1;
            logic signed [OUT_WIDTH-1:0]  ai, aq;
            logic signed [OUT_WIDTH:0]    si, sq;   // one extra bit for the sum

            s0 = bits[(2*p)*IN_WIDTH   +: IN_WIDTH];
            s1 = bits[(2*p+1)*IN_WIDTH +: IN_WIDTH];

            // MSBs -> I, LSBs -> Q
            i0 = map_level(s0[IN_WIDTH-1 -: 2]);
            q0 = map_level(s0[1:0]);
            i1 = map_level(s1[IN_WIDTH-1 -: 2]);
            q1 = map_level(s1[1:0]);

            // Interpolation: arithmetic mean of consecutive symbols
            si = i0 + i1;
            sq = q0 + q1;
            ai = si >>> 1;
            aq = sq >>> 1;

            // Output order: mapped symbol, interpolated value, mapped symbol
            I[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = i0;
            I[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = ai;
            I[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = i1;

            Q[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = q0;
            Q[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = aq;
            Q[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = q1;
        end
    end

endmodule
