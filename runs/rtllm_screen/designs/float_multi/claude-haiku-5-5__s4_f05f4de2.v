module float_multi (
    input              clk,
    input              rst,
    input      [31:0]  a,
    input      [31:0]  b,
    output reg [31:0]  z
);

    reg [2:0]        counter;

    reg [23:0]       a_mantissa, b_mantissa, z_mantissa;
    reg signed [9:0] a_exponent, b_exponent, z_exponent;
    reg              a_sign, b_sign, z_sign;
    reg [49:0]       product;
    reg              guard_bit, round_bit, sticky;

    // Special-case flags captured in cycle 0
    reg a_nan, b_nan, a_inf, b_inf, a_zero, b_zero;

    // Working variables for rounding / normalization (cycle 2)
    reg signed [9:0] exp_adj;
    reg [26:0]       ext;
    reg              lost;
    reg [24:0]       mant_r;
    reg [7:0]        exp_field;
    integer          i;

    // Working variables for input normalization (cycle 0)
    reg [23:0]       tm;
    reg signed [9:0] te;

    always @(posedge clk) begin
        if (rst) begin
            counter <= 3'd0;
            z       <= 32'd0;
        end else begin
            case (counter)
                3'd0: begin
                    // Input processing: unpack a
                    a_sign <= a[31];
                    a_nan  <= (a[30:23] == 8'hFF) && (a[22:0] != 23'd0);
                    a_inf  <= (a[30:23] == 8'hFF) && (a[22:0] == 23'd0);
                    a_zero <= (a[30:0] == 31'd0);
                    if (a[30:23] == 8'd0) begin
                        // Subnormal: normalize mantissa
                        tm = {1'b0, a[22:0]};
                        te = 10'sd1;
                        for (i = 0; i < 23; i = i + 1) begin
                            if (tm[23] == 1'b0) begin
                                tm = tm << 1;
                                te = te - 10'sd1;
                            end
                        end
                        a_mantissa <= tm;
                        a_exponent <= te;
                    end else begin
                        a_mantissa <= {1'b1, a[22:0]};
                        a_exponent <= {2'b00, a[30:23]};
                    end

                    // Input processing: unpack b
                    b_sign <= b[31];
                    b_nan  <= (b[30:23] == 8'hFF) && (b[22:0] != 23'd0);
                    b_inf  <= (b[30:23] == 8'hFF) && (b[22:0] == 23'd0);
                    b_zero <= (b[30:0] == 31'd0);
                    if (b[30:23] == 8'd0) begin
                        tm = {1'b0, b[22:0]};
                        te = 10'sd1;
                        for (i = 0; i < 23; i = i + 1) begin
                            if (tm[23] == 1'b0) begin
                                tm = tm << 1;
                                te = te - 10'sd1;
                            end
                        end
                        b_mantissa <= tm;
                        b_exponent <= te;
                    end else begin
                        b_mantissa <= {1'b1, b[22:0]};
                        b_exponent <= {2'b00, b[30:23]};
                    end

                    counter <= 3'd1;
                end

                3'd1: begin
                    // Multiplication of mantissas and exponent/sign computation
                    product    <= a_mantissa * b_mantissa;
                    z_exponent <= a_exponent + b_exponent - 127;
                    z_sign     <= a_sign ^ b_sign;
                    counter    <= 3'd2;
                end

                3'd2: begin
                    // Normalization, rounding, special cases and output packing
                    if (a_nan || b_nan || (a_inf && b_zero) || (a_zero && b_inf)) begin
                        z <= 32'h7FC00000;
                    end else if (a_inf || b_inf) begin
                        z <= {z_sign, 8'hFF, 23'd0};
                    end else if (a_zero || b_zero) begin
                        z <= {z_sign, 31'd0};
                    end else begin
                        // Normalize product (binary point after bit 46)
                        if (product[47]) begin
                            exp_adj = z_exponent + 10'sd1;
                            ext = {product[47:24], product[23], product[22], |product[21:0]};
                        end else begin
                            exp_adj = z_exponent;
                            ext = {product[46:23], product[22], product[21], |product[20:0]};
                        end

                        // Subnormal result: shift right, collecting sticky
                        if (exp_adj <= 0) begin
                            lost = 1'b0;
                            for (i = 0; i < 27; i = i + 1) begin
                                if (i < (1 - exp_adj)) begin
                                    lost = lost | ext[0];
                                    ext  = ext >> 1;
                                end
                            end
                            ext[0] = ext[0] | lost;
                            exp_adj = 10'sd0;
                        end

                        // Round to nearest, ties to even
                        guard_bit = ext[2];
                        round_bit = ext[1];
                        sticky    = ext[0];
                        mant_r = {1'b0, ext[26:3]} +
                                 ((guard_bit & (round_bit | sticky | ext[3])) ? 25'd1 : 25'd0);

                        if (mant_r[24]) begin
                            z_mantissa = mant_r[24:1];
                            exp_adj    = exp_adj + 10'sd1;
                        end else begin
                            z_mantissa = mant_r[23:0];
                        end

                        // Overflow / underflow / normal packing
                        if (exp_adj >= 10'sd255) begin
                            z <= {z_sign, 8'hFF, 23'd0};
                        end else begin
                            if (exp_adj == 10'sd0)
                                exp_field = {7'd0, z_mantissa[23]};
                            else
                                exp_field = exp_adj[7:0];
                            z <= {z_sign, exp_field, z_mantissa[22:0]};
                        end
                    end
                    counter <= 3'd0;
                end

                default: counter <= 3'd0;
            endcase
        end
    end

endmodule
