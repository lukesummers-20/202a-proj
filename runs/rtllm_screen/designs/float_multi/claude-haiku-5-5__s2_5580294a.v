module float_multi (
    input              clk,
    input              rst,
    input      [31:0]  a,
    input      [31:0]  b,
    output reg [31:0]  z
);

    // Internal sequencing and datapath registers
    reg [2:0]  counter;
    reg [23:0] a_mantissa, b_mantissa, z_mantissa;
    reg [9:0]  a_exponent, b_exponent, z_exponent;
    reg        a_sign, b_sign, z_sign;
    reg [49:0] product;
    reg        guard_bit, round_bit, sticky;

    // Special-case flags
    reg a_nan, b_nan, a_inf, b_inf, a_zero, b_zero;

    // Rounding helpers
    reg        round_up;
    reg [24:0] rounded;

    always @(posedge clk) begin
        if (rst) begin
            counter     <= 3'd0;
            z           <= 32'd0;
            a_mantissa  <= 24'd0;
            b_mantissa  <= 24'd0;
            z_mantissa  <= 24'd0;
            a_exponent  <= 10'd0;
            b_exponent  <= 10'd0;
            z_exponent  <= 10'd0;
            a_sign      <= 1'b0;
            b_sign      <= 1'b0;
            z_sign      <= 1'b0;
            product     <= 50'd0;
            guard_bit   <= 1'b0;
            round_bit   <= 1'b0;
            sticky      <= 1'b0;
            a_nan       <= 1'b0;
            b_nan       <= 1'b0;
            a_inf       <= 1'b0;
            b_inf       <= 1'b0;
            a_zero      <= 1'b0;
            b_zero      <= 1'b0;
            round_up    <= 1'b0;
            rounded     <= 25'd0;
        end else begin
            case (counter)
                // Stage 0: unpack inputs and detect special cases
                3'd0: begin
                    a_sign     <= a[31];
                    b_sign     <= b[31];
                    a_exponent <= {2'b00, a[30:23]};
                    b_exponent <= {2'b00, b[30:23]};

                    // Denormal inputs are flushed to zero (hidden bit = 0)
                    a_mantissa <= (a[30:23] == 8'd0) ? 24'd0 : {1'b1, a[22:0]};
                    b_mantissa <= (b[30:23] == 8'd0) ? 24'd0 : {1'b1, b[22:0]};

                    a_zero <= (a[30:23] == 8'd0);
                    b_zero <= (b[30:23] == 8'd0);
                    a_inf  <= (a[30:23] == 8'hFF) && (a[22:0] == 23'd0);
                    b_inf  <= (b[30:23] == 8'hFF) && (b[22:0] == 23'd0);
                    a_nan  <= (a[30:23] == 8'hFF) && (a[22:0] != 23'd0);
                    b_nan  <= (b[30:23] == 8'hFF) && (b[22:0] != 23'd0);

                    counter <= 3'd1;
                end

                // Stage 1: multiply mantissas, compute sign and exponent
                3'd1: begin
                    z_sign     <= a_sign ^ b_sign;
                    // z_exp = a_exp + b_exp - 127 (mod 1024); negative results wrap to >= 512
                    z_exponent <= a_exponent + b_exponent + 10'd897;
                    product    <= a_mantissa * b_mantissa;
                    counter    <= 3'd2;
                end

                // Stage 2: normalize product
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
                    counter <= 3'd3;
                end

                // Stage 3: round to nearest, ties to even
                3'd3: begin
                    round_up <= guard_bit & (round_bit | sticky | z_mantissa[0]);
                    rounded  <= {1'b0, z_mantissa} + {24'd0, (guard_bit & (round_bit | sticky | z_mantissa[0]))};
                    counter  <= 3'd4;
                end

                // Stage 4: final adjustment, special-case selection, and packing
                3'd4: begin
                    if (rounded[24]) begin
                        z_mantissa <= rounded[24:1];
                        z_exponent <= z_exponent + 10'd1;
                    end else begin
                        z_mantissa <= rounded[23:0];
                    end
                    counter <= 3'd0;
                end

                default: counter <= 3'd0;
            endcase

            // Output generation (updated at end of each sequence)
            if (counter == 3'd4) begin
                if (a_nan || b_nan || (a_inf && b_zero) || (a_zero && b_inf)) begin
                    z <= 32'h7FC00000;                       // NaN
                end else if (a_inf || b_inf) begin
                    z <= {z_sign, 8'hFF, 23'd0};             // Infinity
                end else if (a_zero || b_zero) begin
                    z <= {z_sign, 31'd0};                    // Zero
                end else if (z_exponent[9]) begin
                    z <= {z_sign, 31'd0};                    // Underflow -> zero
                end else if (z_exponent >= 10'd255 || (rounded[24] && (z_exponent + 10'd1) >= 10'd255)) begin
                    z <= {z_sign, 8'hFF, 23'd0};             // Overflow -> infinity
                end else begin
                    z <= {z_sign, z_exponent[7:0], (rounded[24] ? rounded[23:1] : rounded[22:0])};
                end
            end
        end
    end

endmodule
