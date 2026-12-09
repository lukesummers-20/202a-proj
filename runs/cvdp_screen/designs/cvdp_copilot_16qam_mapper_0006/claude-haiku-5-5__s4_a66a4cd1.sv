module qam16_demapper_interpolated #(
  parameter int N               = 4,   // Number of original (mapped) symbols, even, >= 2
  parameter int OUT_WIDTH       = 4,   // Bit width of each output symbol (fixed at 4)
  parameter int IN_WIDTH        = 3,   // Bit width of each I/Q component (fixed at 3)
  parameter int ERROR_THRESHOLD = 1    // Max allowed |interpolated - expected| before flagging
)(
  input  logic [(N + N/2)*IN_WIDTH-1:0] I,
  input  logic [(N + N/2)*IN_WIDTH-1:0] Q,
  output logic [N*OUT_WIDTH-1:0]        bits,
  output logic                          error_flag
);

  localparam int CALC_W = IN_WIDTH + 1;
  localparam int GROUPS = N / 2;

  // Sign-extend an IN_WIDTH signed value to CALC_W bits
  function automatic logic signed [CALC_W-1:0] sext(input logic [IN_WIDTH-1:0] v);
    sext = $signed({{(CALC_W-IN_WIDTH){v[IN_WIDTH-1]}}, v});
  endfunction

  // Map a QAM16 level (-3, -1, 1, 3) to its 2-bit code
  function automatic logic [1:0] map_level(input logic [IN_WIDTH-1:0] v);
    case (v)
      3'b101:  map_level = 2'b00; // -3
      3'b111:  map_level = 2'b01; // -1
      3'b001:  map_level = 2'b10; //  1
      3'b011:  map_level = 2'b11; //  3
      default: map_level = 2'b00;
    endcase
  endfunction

  // Returns 1 when the interpolated sample deviates from the average
  // of its two neighbouring mapped samples by more than ERROR_THRESHOLD
  function automatic logic dev_exceeds(input logic [IN_WIDTH-1:0] left,
                                       input logic [IN_WIDTH-1:0] mid,
                                       input logic [IN_WIDTH-1:0] right);
    logic signed [CALC_W-1:0] sum;
    logic signed [CALC_W-1:0] avg;
    logic signed [CALC_W-1:0] diff;
    logic        [CALC_W-1:0] absd;
    begin
      sum  = sext(left) + sext(right);
      avg  = sum >>> 1;
      diff = sext(mid) - avg;
      absd = (diff < 0) ? CALC_W'(-diff) : CALC_W'(diff);
      dev_exceeds = (absd > CALC_W'(ERROR_THRESHOLD));
    end
  endfunction

  always_comb begin
    error_flag = 1'b0;

    // Error detection on interpolated samples (pattern: mapped, interp, mapped)
    for (int g = 0; g < GROUPS; g++) begin
      if (dev_exceeds(I[(3*g)*IN_WIDTH +: IN_WIDTH],
                      I[(3*g+1)*IN_WIDTH +: IN_WIDTH],
                      I[(3*g+2)*IN_WIDTH +: IN_WIDTH]))
        error_flag = 1'b1;

      if (dev_exceeds(Q[(3*g)*IN_WIDTH +: IN_WIDTH],
                      Q[(3*g+1)*IN_WIDTH +: IN_WIDTH],
                      Q[(3*g+2)*IN_WIDTH +: IN_WIDTH]))
        error_flag = 1'b1;
    end

    // Demap mapped symbols: MSBs from I, LSBs from Q
    for (int k = 0; k < N; k++) begin
      int pos;
      pos = (k % 2 == 0) ? (3*(k/2)) : (3*(k/2) + 2);
      bits[k*OUT_WIDTH +: OUT_WIDTH] = {map_level(I[pos*IN_WIDTH +: IN_WIDTH]),
                                        map_level(Q[pos*IN_WIDTH +: IN_WIDTH])};
    end
  end

endmodule
