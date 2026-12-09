module qam16_demapper_interpolated #(
    parameter int N               = 4,   // number of original (mapped) symbols, multiple of 2
    parameter int OUT_WIDTH       = 4,   // bits per output symbol (fixed)
    parameter int IN_WIDTH        = 3,   // bits per I/Q component (fixed)
    parameter int ERROR_THRESHOLD = 1    // max allowed |interpolated - expected|
) (
    input  logic [(N + N/2)*IN_WIDTH-1:0] I,
    input  logic [(N + N/2)*IN_WIDTH-1:0] Q,
    output logic [N*OUT_WIDTH-1:0]        bits,
    output logic                          error_flag
);

    localparam int G = N / 2;  // number of interpolation groups

    // Map a signed QAM16 level {-3,-1,1,3} (or nearby value) to 2 bits.
    //  -3 -> 00, -1 -> 01, 1 -> 10, 3 -> 11
    function automatic logic [1:0] slice2(input logic [IN_WIDTH-1:0] v);
        logic signed [IN_WIDTH-1:0] s;
        s = v;
        slice2[1] = ~s[IN_WIDTH-1];                 // non-negative -> 1
        slice2[0] = (s >= 2) || (s == -1);          // 3 -> 1, -1 -> 1, others -> 0
    endfunction

    // Returns 1 when the interpolated sample 'c' deviates from the average of
    // the surrounding mapped samples 'a' and 'b' by more than ERROR_THRESHOLD.
    function automatic logic chk_err(input logic [IN_WIDTH-1:0] a,
                                     input logic [IN_WIDTH-1:0] b,
                                     input logic [IN_WIDTH-1:0] c);
        logic signed [IN_WIDTH:0] sa, sb, sc, sum, avg, diff;
        integer d;
        sa   = {a[IN_WIDTH-1], a};   // sign-extend to IN_WIDTH+1 bits
        sb   = {b[IN_WIDTH-1], b};
        sc   = {c[IN_WIDTH-1], c};
        sum  = sa + sb;              // IN_WIDTH+1 bits, no overflow for valid range
        avg  = sum >>> 1;            // divide by 2
        diff = sc - avg;             // IN_WIDTH+1 bits
        d    = diff;
        if (d < 0) d = -d;           // absolute value
        chk_err = (d > ERROR_THRESHOLD);
    endfunction

    logic [G-1:0] err_grp;

    generate
        for (genvar g = 0; g < G; g++) begin : g_grp
            // Input layout per group: [mapped 2g][interpolated][mapped 2g+1]
            localparam int E0 = 3*g;       // element index of first mapped sample
            localparam int EI = 3*g + 1;   // element index of interpolated sample
            localparam int E1 = 3*g + 2;   // element index of second mapped sample

            wire [IN_WIDTH-1:0] mI0 = I[E0*IN_WIDTH +: IN_WIDTH];
            wire [IN_WIDTH-1:0] mI1 = I[E1*IN_WIDTH +: IN_WIDTH];
            wire [IN_WIDTH-1:0] iI  = I[EI*IN_WIDTH +: IN_WIDTH];

            wire [IN_WIDTH-1:0] mQ0 = Q[E0*IN_WIDTH +: IN_WIDTH];
            wire [IN_WIDTH-1:0] mQ1 = Q[E1*IN_WIDTH +: IN_WIDTH];
            wire [IN_WIDTH-1:0] iQ  = Q[EI*IN_WIDTH +: IN_WIDTH];

            // Demap the two mapped symbols of this group
            assign bits[(2*g)*OUT_WIDTH   +: OUT_WIDTH] = {slice2(mI0), slice2(mQ0)};
            assign bits[(2*g+1)*OUT_WIDTH +: OUT_WIDTH] = {slice2(mI1), slice2(mQ1)};

            // Interpolation error check for I and Q
            assign err_grp[g] = chk_err(mI0, mI1, iI) | chk_err(mQ0, mQ1, iQ);
        end
    endgenerate

    assign error_flag = |err_grp;

endmodule
