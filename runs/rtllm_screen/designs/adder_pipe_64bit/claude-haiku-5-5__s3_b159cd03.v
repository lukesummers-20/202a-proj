module adder_pipe_64bit (
    input              clk,
    input              rst_n,
    input              i_en,
    input      [63:0]  adda,
    input      [63:0]  addb,
    output reg [64:0]  result,
    output reg         o_en
);

    // Stage 1 registers: slice 0 (bits [15:0]) computed, remaining operands held
    reg [15:0] sum_s1;
    reg        c_s1;
    reg [47:0] a_s1, b_s1;
    reg        en_s1;

    // Stage 2 registers: slices 0..1 (bits [31:0]) computed, remaining operands held
    reg [31:0] sum_s2;
    reg        c_s2;
    reg [31:0] a_s2, b_s2;
    reg        en_s2;

    // Stage 3 registers: slices 0..2 (bits [47:0]) computed, remaining operands held
    reg [47:0] sum_s3;
    reg        c_s3;
    reg [15:0] a_s3, b_s3;
    reg        en_s3;

    // Combinational temporaries (17-bit: 16-bit sum plus carry-out)
    wire [16:0] t0 = {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
    wire [16:0] t1 = {1'b0, a_s1[15:0]} + {1'b0, b_s1[15:0]} + {16'd0, c_s1};
    wire [16:0] t2 = {1'b0, a_s2[15:0]} + {1'b0, b_s2[15:0]} + {16'd0, c_s2};
    wire [16:0] t3 = {1'b0, a_s3[15:0]} + {1'b0, b_s3[15:0]} + {16'd0, c_s3};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_s1 <= 16'd0;
            c_s1   <= 1'b0;
            a_s1   <= 48'd0;
            b_s1   <= 48'd0;
            en_s1  <= 1'b0;

            sum_s2 <= 32'd0;
            c_s2   <= 1'b0;
            a_s2   <= 32'd0;
            b_s2   <= 32'd0;
            en_s2  <= 1'b0;

            sum_s3 <= 48'd0;
            c_s3   <= 1'b0;
            a_s3   <= 16'd0;
            b_s3   <= 16'd0;
            en_s3  <= 1'b0;

            result <= 65'd0;
            o_en   <= 1'b0;
        end else begin
            // Stage 1: lower 16-bit slice
            sum_s1 <= t0[15:0];
            c_s1   <= t0[16];
            a_s1   <= adda[63:16];
            b_s1   <= addb[63:16];
            en_s1  <= i_en;

            // Stage 2: second 16-bit slice
            sum_s2 <= {t1[15:0], sum_s1};
            c_s2   <= t1[16];
            a_s2   <= a_s1[47:16];
            b_s2   <= b_s1[47:16];
            en_s2  <= en_s1;

            // Stage 3: third 16-bit slice
            sum_s3 <= {t2[15:0], sum_s2};
            c_s3   <= t2[16];
            a_s3   <= a_s2[31:16];
            b_s3   <= b_s2[31:16];
            en_s3  <= en_s2;

            // Stage 4: final 16-bit slice and carry-out
            result <= {t3, sum_s3};
            o_en   <= en_s3;
        end
    end

endmodule
