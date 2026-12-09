// File: rtl/16qam_mapper.sv
// QAM16 mapper with interpolation (purely combinational)

module qam16_mapper_interpolated #(
    parameter int N         = 4,   // Number of input symbols (>= 2, even)
    parameter int IN_WIDTH  = 4,   // Bits per input symbol (fixed at 4)
    parameter int OUT_WIDTH = 3    // Bits per output component (fixed at 3)
) (
    input  logic [N*IN_WIDTH-1:0]         bits,
    output logic [(N+N/2)*OUT_WIDTH-1:0]  I,
    output logic [(N+N/2)*OUT_WIDTH-1:0]  Q
);

    // Map a 2-bit field to a QAM16 level:
    // 00 -> -3, 01 -> -1, 10 -> +1, 11 -> +3  (i.e. 2*value - 3)
    function automatic logic signed [OUT_WIDTH-1:0] map_level(input logic [1:0] b);
        integer lvl;
        begin
            lvl = 2 * int'(b) - 3;
            map_level = lvl[OUT_WIDTH-1:0];
        end
    endfunction

    // Arithmetic mean of two signed OUT_WIDTH values.
    // Sum is computed with OUT_WIDTH+1 bits to avoid overflow, then
    // divided by 2 via arithmetic right shift.
    function automatic logic signed [OUT_WIDTH-1:0] interp(
        input logic signed [OUT_WIDTH-1:0] x,
        input logic signed [OUT_WIDTH-1:0] y
    );
        logic signed [OUT_WIDTH:0] sum;
        logic signed [OUT_WIDTH:0] half;
        begin
            sum  = {x[OUT_WIDTH-1], x} + {y[OUT_WIDTH-1], y};
            half = sum >>> 1;
            interp = half[OUT_WIDTH-1:0];
        end
    endfunction

    // Each pair of symbols (A, B) produces three outputs: map(A), interp(A,B), map(B)
    generate
        for (genvar p = 0; p < N/2; p++) begin : g_pair
            localparam int A = 2*p;
            localparam int B = 2*p + 1;

            logic signed [OUT_WIDTH-1:0] ai, aq, bi, bq, mi, mq;

            // MSBs -> I, LSBs -> Q
            assign ai = map_level(bits[A*IN_WIDTH + IN_WIDTH-1 -: 2]);
            assign aq = map_level(bits[A*IN_WIDTH +: 2]);
            assign bi = map_level(bits[B*IN_WIDTH + IN_WIDTH-1 -: 2]);
            assign bq = map_level(bits[B*IN_WIDTH +: 2]);

            // Interpolated values
            assign mi = interp(ai, bi);
            assign mq = interp(aq, bq);

            // Output arrangement: mapped A, interpolated, mapped B
            assign I[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = ai;
            assign I[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = mi;
            assign I[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = bi;

            assign Q[(3*p)*OUT_WIDTH   +: OUT_WIDTH] = aq;
            assign Q[(3*p+1)*OUT_WIDTH +: OUT_WIDTH] = mq;
            assign Q[(3*p+2)*OUT_WIDTH +: OUT_WIDTH] = bq;
        end
    endgenerate

endmodule
