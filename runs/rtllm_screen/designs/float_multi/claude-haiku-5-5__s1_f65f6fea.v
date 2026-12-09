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
    reg        is_special;
    reg [31:0] special_z;

    // Temporaries
    integer    i;
    integer    ea, eb, ez;
    integer    sh;
    reg [23:0] tm_a, tm_b;
    reg [24:0] rnd;
    reg [23:0] tmp;

    // Input classification (combinational, sampled in counter==0)
    wire a_expall  = &a[30:23];
    wire b_expall  = &b[30:23];
    wire a_frac_nz = |a[22:0];
    wire b_frac_nz = |b[22:0];
    wire a_zero    = ~|a[30:0];
    wire b_zero    = ~|b[30:0];
    wire a_inf     = a_expall & ~a_frac_nz;
    wire b_inf     = b_expall & ~b_frac_nz;

    wire nan_in  = (a_expall & a_frac_nz) | (b_expall & b_frac_nz) |
                   (a_inf & b_zero)       | (b_inf & a_zero);
    wire inf_in  = a_inf | b_inf;
    wire zero_in = a_zero | b_zero;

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
            is_special <= 1'b0;
            special_z  <= 32'd0;
        end else begin
            case (counter)
                // Cycle 0: unpack inputs and detect special cases
                3'd0: begin
                    a_sign     <= a[31];
                    b_sign     <= b[31];
                    z_sign     <= a[31] ^ b[31];
                    a_exponent <= (a[30:23] == 8'd0) ? 10'd1 : {2'b00, a[30:23]};
                    b_exponent <= (b[30:23] == 8'd0) ? 10'd1 : {2'b00, b[30:23]};
                    a_mantissa <= (a[30:23] == 8'd0) ? {1'b0, a[22:0]} : {1'b1, a[22:0]};
                    b_mantissa <= (b[30:23] == 8'd0) ? {1'b0, b[22:0]} : {1'b1, b[22:0]};
                    is_special <= nan_in | inf_in | zero_in;
                    if (nan_in)
                        special_z <= 32'h7FC00000;
                    else if (inf_in)
                        special_z <= {a[31] ^ b[31], 8'hFF, 23'd0};
                    else
                        special_z <= {a[31] ^ b[31], 31'd0};
                    counter    <= 3'd1;
                end

                // Cycle 1: normalize mantissas and compute exponent
                3'd1: begin
                    tm_a = a_mantissa;
                    tm_b = b_mantissa;
                    ea   = $signed(a_exponent);
                    eb   = $signed(b_exponent);
                    for (i = 0; i < 24; i = i + 1) begin
                        if (!tm_a[23]) begin
                            tm_a = tm_a << 1;
                            ea   = ea - 1;
                        end
                    end
                    for (i = 0; i < 24; i = i + 1) begin
                        if (!tm_b[23]) begin
                            tm_b = tm_b << 1;
                            eb   = eb - 1;
                        end
                    end
                    a_mantissa <= tm_a;
                    b_mantissa <= tm_b;
                    a_exponent <= ea[9:0];
                    b_exponent <= eb[9:0];
                    z_exponent <= (ea + eb - 127);
                    counter    <= 3'd2;
                end

                // Cycle 2: mantissa multiplication
                3'd2: begin
                    product <= a_mantissa * b_mantissa;
                    counter <= 3'd3;
                end

                // Cycle 3: normalize product and extract rounding bits
                3'd3: begin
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
                    counter <= 3'd4;
                end

                // Cycle 4: round to nearest even
                3'd4: begin
                    rnd = {1'b0, z_mantissa} +
                          {24'd0, (guard_bit & (round_bit | sticky | z_mantissa[0]))};
                    if (rnd[24]) begin
                        z_mantissa <= rnd[24:1];
                        z_exponent <= z_exponent + 10'd1;
                    end else begin
                        z_mantissa <= rnd[23:0];
                    end
                    counter <= 3'd5;
                end

                // Cycle 5: pack result, handle overflow/underflow
                3'd5: begin
                    if (is_special) begin
                        z <= special_z;
                    end else begin
                        ez = $signed(z_exponent);
                        if (ez >= 255) begin
                            z <= {z_sign, 8'hFF, 23'd0};
                        end else if (ez <= 0) begin
                            sh = 1 - ez;
                            if (sh >= 24) begin
                                z <= {z_sign, 31'd0};
                            end else begin
                                tmp = z_mantissa >> sh;
                                z   <= {z_sign, 8'd0, tmp[22:0]};
                            end
                        end else begin
                            z <= {z_sign, ez[7:0], z_mantissa[22:0]};
                        end
                    end
                    counter <= 3'd0;
                end

                default: begin
                    counter <= 3'd0;
                end
            endcase
        end
    end

endmodule
