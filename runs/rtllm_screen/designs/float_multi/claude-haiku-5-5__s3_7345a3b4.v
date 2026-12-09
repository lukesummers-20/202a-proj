module float_multi (
    input              clk,
    input              rst,
    input      [31:0]  a,
    input      [31:0]  b,
    output reg [31:0]  z
);

    // Internal signals
    reg [2:0]  counter;
    reg [23:0] a_mantissa, b_mantissa, z_mantissa;
    reg [9:0]  a_exponent, b_exponent, z_exponent;
    reg        a_sign, b_sign, z_sign;
    reg [49:0] product;
    reg        guard_bit, round_bit, sticky;

    // Special-case handling
    reg        special;
    reg [31:0] special_z;

    // Temporaries for normalization / rounding
    reg [23:0] norm_m;
    reg [24:0] rsum;
    integer    e;
    integer    e2;

    // Combinational special-case detection on the raw inputs
    wire a_exp_ones = (a[30:23] == 8'hFF);
    wire b_exp_ones = (b[30:23] == 8'hFF);
    wire a_exp_zero = (a[30:23] == 8'h00);
    wire b_exp_zero = (b[30:23] == 8'h00);
    wire a_frac_zero = (a[22:0] == 23'd0);
    wire b_frac_zero = (b[22:0] == 23'd0);

    wire a_nan  = a_exp_ones & ~a_frac_zero;
    wire b_nan  = b_exp_ones & ~b_frac_zero;
    wire a_inf  = a_exp_ones &  a_frac_zero;
    wire b_inf  = b_exp_ones &  b_frac_zero;
    // Denormal inputs are flushed to zero
    wire a_zero = a_exp_zero;
    wire b_zero = b_exp_zero;
    wire res_sign = a[31] ^ b[31];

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
            special    <= 1'b0;
            special_z  <= 32'd0;
            norm_m     <= 24'd0;
            rsum       <= 25'd0;
            e          <= 0;
            e2         <= 0;
        end else begin
            case (counter)
                // Stage 0: input extraction and special-case detection
                3'd0: begin
                    a_sign     <= a[31];
                    b_sign     <= b[31];
                    a_exponent <= {2'b00, a[30:23]};
                    b_exponent <= {2'b00, b[30:23]};
                    a_mantissa <= a_zero ? 24'd0 : {1'b1, a[22:0]};
                    b_mantissa <= b_zero ? 24'd0 : {1'b1, b[22:0]};

                    if (a_nan || b_nan) begin
                        special   <= 1'b1;
                        special_z <= {1'b0, 8'hFF, 1'b1, 22'd0};          // qNaN
                    end else if ((a_inf && b_zero) || (b_inf && a_zero)) begin
                        special   <= 1'b1;
                        special_z <= {1'b0, 8'hFF, 1'b1, 22'd0};          // inf*0 -> NaN
                    end else if (a_inf || b_inf) begin
                        special   <= 1'b1;
                        special_z <= {res_sign, 8'hFF, 23'd0};            // infinity
                    end else if (a_zero || b_zero) begin
                        special   <= 1'b1;
                        special_z <= {res_sign, 31'd0};                   // zero
                    end else begin
                        special   <= 1'b0;
                        special_z <= 32'd0;
                    end

                    counter <= 3'd1;
                end

                // Stage 1: mantissa multiplication and exponent addition
                3'd1: begin
                    product    <= a_mantissa * b_mantissa;   // 48-bit result
                    z_exponent <= a_exponent + b_exponent - 10'd127;
                    z_sign     <= a_sign ^ b_sign;
                    counter    <= 3'd2;
                end

                // Stage 2: normalization, rounding (round-to-nearest-even)
                3'd2: begin
                    e = $signed(z_exponent);
                    if (product[47]) begin
                        norm_m    = product[47:24];
                        guard_bit <= product[23];
                        round_bit <= product[22];
                        sticky    <= |product[21:0];
                        e         = e + 1;
                    end else begin
                        norm_m    = product[46:23];
                        guard_bit <= product[22];
                        round_bit <= product[21];
                        sticky    <= |product[20:0];
                    end

                    rsum = {1'b0, norm_m} +
                           ((guard_bit & (round_bit | sticky | norm_m[0])) ? 25'd1 : 25'd0);
                    // NOTE: guard/round/sticky are registered above; use the
                    // values computed from the product directly for correctness.
                    if (product[47]) begin
                        rsum = {1'b0, product[47:24]} +
                               ((product[23] & (product[22] | (|product[21:0]) | product[24])) ? 25'd1 : 25'd0);
                    end else begin
                        rsum = {1'b0, product[46:23]} +
                               ((product[22] & (product[21] | (|product[20:0]) | product[23])) ? 25'd1 : 25'd0);
                    end

                    if (rsum[24]) begin
                        z_mantissa <= rsum[24:1];
                        e          = e + 1;
                    end else begin
                        z_mantissa <= rsum[23:0];
                    end

                    z_exponent <= e[9:0];
                    counter    <= 3'd3;
                end

                // Stage 3: range check (overflow / underflow) and output packing
                3'd3: begin
                    e2 = $signed(z_exponent);
                    if (special) begin
                        z <= special_z;
                    end else if (e2 <= 0) begin
                        z <= {z_sign, 31'd0};                              // underflow -> zero
                    end else if (e2 >= 255) begin
                        z <= {z_sign, 8'hFF, 23'd0};                       // overflow -> infinity
                    end else begin
                        z <= {z_sign, e2[7:0], z_mantissa[22:0]};
                    end
                    counter <= 3'd0;
                end

                default: counter <= 3'd0;
            endcase
        end
    end

endmodule
