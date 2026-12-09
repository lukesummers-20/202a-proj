// rtl/16qam_mapper.sv
// QAM16 mapper with interpolation (combinational)

module qam16_mapper_interpolated #(
    parameter int N         = 4,   // Number of input symbols (even, >= 2)
    parameter int IN_WIDTH  = 4,   // Bit width of each input symbol (fixed at 4)
    parameter int OUT_WIDTH = 3    // Bit width of output components (fixed at 3)
) (
    input  logic [N*IN_WIDTH-1:0]             bits,
    output logic [(N + N/2)*OUT_WIDTH-1:0]    I,
    output logic [(N + N/2)*OUT_WIDTH-1:0]    Q
);

    // Map a 2-bit Gray-free level code to a signed QAM16 level
    // 00 -> -3, 01 -> -1, 10 -> 1, 11 -> 3
    function automatic logic signed [OUT_WIDTH-1:0] map_level(input logic [1:0] b);
        case (b)
            2'b00:   map_level = -OUT_WIDTH'(3);
            2'b01:   map_level = -OUT_WIDTH'(1);
            2'b10:   map_level =  OUT_WIDTH'(1);
            default: map_level =  OUT_WIDTH'(3);
        endcase
    endfunction

    always_comb begin
        logic signed [OUT_WIDTH-1:0] ai, aq, bi, bq;
        logic signed [OUT_WIDTH:0]   si, sq;
        logic signed [OUT_WIDTH:0]   mi, mq;

        I = '0;
        Q = '0;

        for (int p = 0; p < N/2; p++) begin
            // First symbol of the pair (symbol index 2p)
            ai = map_level(bits[(2*p)*IN_WIDTH + IN_WIDTH - 1 -: 2]); // MSBs -> I
            aq = map_level(bits[(2*p)*IN_WIDTH +: 2]);                // LSBs -> Q

            // Second symbol of the pair (symbol index 2p+1)
            bi = map_level(bits[(2*p+1)*IN_WIDTH + IN_WIDTH - 1 -: 2]);
            bq = map_level(bits[(2*p+1)*IN_WIDTH +: 2]);

            // Sign-extend to OUT_WIDTH+1 and add
            si = $signed({ai[OUT_WIDTH-1], ai}) + $signed({bi[OUT_WIDTH-1], bi});
            sq = $signed({aq[OUT_WIDTH-1], aq}) + $signed({bq[OUT_WIDTH-1], bq});

            // Arithmetic mean: divide by 2 (sum of two odd levels is always even -> exact)
            mi = si >>> 1;
            mq = sq >>> 1;

            // Output arrangement: first symbol, interpolated, second symbol
            I[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = ai;
            I[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = mi[OUT_WIDTH-1:0];
            I[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = bi;

            Q[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = aq;
            Q[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = mq[OUT_WIDTH-1:0];
            Q[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = bq;
        end
    end

endmodule
