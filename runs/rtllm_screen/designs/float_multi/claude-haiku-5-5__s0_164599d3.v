module float_multi (
    input              clk,
    input              rst,
    input      [31:0]  a,
    input      [31:0]  b,
    output reg [31:0]  z
);

    // ------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------
    reg [2:0]  counter;

    reg [23:0] a_mantissa, b_mantissa, z_mantissa;
    reg [9:0]  a_exponent, b_exponent, z_exponent;
    reg        a_sign, b_sign, z_sign;

    reg [49:0] product;
    reg        guard_bit, round_bit, sticky;

    reg        is_nan, is_inf, is_zero;
    reg [24:0] sum;

    // Temporaries used for denormal normalization / denormal output shifting
    reg [23:0] tm;
    reg [23:0] shifted;
    integer    te;
    integer    e;
    integer    sh;
    integer    i;

    // ------------------------------------------------------------------
    // Combinational classification of the inputs
    // ------------------------------------------------------------------
    wire a_exp_ones = &a[30:23];
    wire a_exp_zero = ~|a[30:23];
    wire a_frac_nz  = |a[22:0];
    wire b_exp_ones = &b[30:23];
    wire b_exp_zero = ~|b[30:23];
    wire b_frac_nz  = |b[22:0];

    wire a_nan_w  = a_exp_ones & a_frac_nz;
    wire a_inf_w  = a_exp_ones & ~a_frac_nz;
    wire a_zero_w = a_exp_zero & ~a_frac_nz;
    wire b_nan_w  = b_exp_ones & b_frac_nz;
    wire b_inf_w  = b_exp_ones & ~b_frac_nz;
    wire b_zero_w = b_exp_zero & ~b_frac_nz;

    // ------------------------------------------------------------------
    // Sequencing: 5-cycle multiply/round/pack pipeline
    //   0: unpack inputs, special-case detection
    //   1: mantissa multiply, exponent add, sign
    //   2: normalization
    //   3: rounding (round-to-nearest-even)
    //   4: exception handling and packing into z
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            counter    <= 3'd0;
            z          <= 32'd0;
            a_mantissa <= 24'd0;
            b_mantissa <= 24'd0;
            z_mantissa <= 24'd0;
            a_exponent <= 10'd0;
            b_exponent <= 10'd0;
            z_exponent <= 10'd0;
            a_sign     <= 1'b0;
            b_sign     <= 1'b0;
            z_sign     <= 1'b0;
            product    <= 50'd0;
            guard_bit  <= 1'b0;
            round_bit  <= 1'b0;
            sticky     <= 1'b0;
            is_nan     <= 1'b0;
            is_inf     <= 1'b0;
            is_zero    <= 1'b0;
        end else begin
            case (counter)
                // --------------------------------------------------------
                // Stage 0: input processing
                // --------------------------------------------------------
                3'd0: begin
                    a_sign <= a[31];
                    b_sign <= b[31];

                    // Operand a
                    if (a_exp_zero) begin
                        tm = {1'b0, a[22:0]};
                        te = 1;
                        for (i = 0; i < 23; i = i + 1) begin
                            if (!tm[23]) begin
                                tm = tm << 1;
                                te = te - 1;
                            end
                        end
                        a_mantissa <= tm;          // denormal normalized (zero stays zero)
                        a_exponent <= te;
                    end else begin
                        a_mantissa <= {1'b1, a[22:0]};
                        a_exponent <= {2'b00, a[30:23]};
                    end

                    // Operand b
                    if (b_exp_zero) begin
                        tm = {1'b0, b[22:0]};
                        te = 1;
                        for (i = 0; i < 23; i = i + 1) begin
                            if (!tm[23]) begin
                                tm = tm << 1;
                                te = te - 1;
                            end
                        end
                        b_mantissa <= tm;
                        b_exponent <= te;
                    end else begin
                        b_mantissa <= {1'b1, b[22:0]};
                        b_exponent <= {2'b00, b[30:23]};
                    end

                    // Special cases
                    is_nan  <= a_nan_w | b_nan_w | (a_inf_w & b_zero_w) | (a_zero_w & b_inf_w);
                    is_inf  <= a_inf_w | b_inf_w;
                    is_zero <= a_zero_w | b_zero_w;
                end

                // --------------------------------------------------------
                // Stage 1: mantissa multiplication and exponent computation
                // --------------------------------------------------------
                3'd1: begin
                    product    <= a_mantissa * b_mantissa;
                    z_exponent <= a_exponent + b_exponent - 10'd127;
                    z_sign     <= a_sign ^ b_sign;
                end

                // --------------------------------------------------------
                // Stage 2: normalization
                // --------------------------------------------------------
                3'd2: begin
                    if (product[47]) begin
                        z_mantissa <= product[47:24];
                        guard_bit  <= product[23];
                        round_bit  <= product[22];
                        sticky     <= |product[21:0];
                        z_exponent <= z_exponent + 10'd1;
                    end else begin
                        z_mantissa <= product[46:23];
                        guard_bit  <= product[22];
                        round_bit  <= product[21];
                        sticky     <= |product[20:0];
                    end
                end

                // --------------------------------------------------------
                // Stage 3: rounding (round to nearest, ties to even)
                // --------------------------------------------------------
                3'd3: begin
                    sum = {1'b0, z_mantissa} +
                          ((guard_bit & (round_bit | sticky | z_mantissa[0])) ? 25'd1 : 25'd0);
                    if (sum[24]) begin
                        z_mantissa <= 24'h800000;
                        z_exponent <= z_exponent + 10'd1;
                    end else begin
                        z_mantissa <= sum[23:0];
                    end
                end

                // --------------------------------------------------------
                // Stage 4: exception handling, overflow/underflow, packing
                // --------------------------------------------------------
                3'd4: begin
                    e = $signed(z_exponent);
                    if (is_nan) begin
                        z <= 32'h7FC00000;                       // quiet NaN
                    end else if (is_inf || (e >= 255)) begin
                        z <= {z_sign, 8'hFF, 23'd0};             // infinity (incl. overflow)
                    end else if (is_zero) begin
                        z <= {z_sign, 31'd0};                    // signed zero
                    end else if (e <= 0) begin
                        // Underflow: produce subnormal by right-shifting the mantissa
                        sh = 1 - e;
                        if (sh >= 24) begin
                            z <= {z_sign, 31'd0};
                        end else begin
                            shifted = z_mantissa >> sh;
                            z <= {z_sign, 8'd0, shifted[22:0]};
                        end
                    end else begin
                        z <= {z_sign, z_exponent[7:0], z_mantissa[22:0]};
                    end
                end

                default: ;
            endcase

            // Cycle counter wraps every 5 cycles
            if (counter == 3'd4)
                counter <= 3'd0;
            else
                counter <= counter + 3'd1;
        end
    end

endmodule
