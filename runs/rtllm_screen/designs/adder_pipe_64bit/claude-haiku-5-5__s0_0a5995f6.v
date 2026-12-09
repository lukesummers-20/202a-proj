module adder_pipe_64bit (
    input              clk,
    input              rst_n,
    input              i_en,
    input      [63:0]  adda,
    input      [63:0]  addb,
    output reg [64:0]  result,
    output reg         o_en
);

    // ------------------------------------------------------------------
    // Stage 1: add bits [15:0]
    // ------------------------------------------------------------------
    reg [15:0] s1;      // low sum bits [15:0]
    reg        c1;      // carry into bit 16
    reg [63:16] a1, b1; // remaining operand bits
    reg        e1;      // valid/enable

    wire [16:0] sum1 = {1'b0, adda[15:0]} + {1'b0, addb[15:0]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1 <= 16'd0;
            c1 <= 1'b0;
            a1 <= 48'd0;
            b1 <= 48'd0;
            e1 <= 1'b0;
        end else begin
            s1 <= sum1[15:0];
            c1 <= sum1[16];
            a1 <= adda[63:16];
            b1 <= addb[63:16];
            e1 <= i_en;
        end
    end

    // ------------------------------------------------------------------
    // Stage 2: add bits [31:16]
    // ------------------------------------------------------------------
    reg [31:0] s2;      // accumulated sum bits [31:0]
    reg        c2;      // carry into bit 32
    reg [63:32] a2, b2;
    reg        e2;

    wire [16:0] sum2_hi = {1'b0, a1[31:16]} + {1'b0, b1[31:16]} + {16'd0, c1};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2 <= 32'd0;
            c2 <= 1'b0;
            a2 <= 32'd0;
            b2 <= 32'd0;
            e2 <= 1'b0;
        end else begin
            s2 <= {sum2_hi[15:0], s1};
            c2 <= sum2_hi[16];
            a2 <= a1[63:32];
            b2 <= b1[63:32];
            e2 <= e1;
        end
    end

    // ------------------------------------------------------------------
    // Stage 3: add bits [47:32]
    // ------------------------------------------------------------------
    reg [47:0] s3;      // accumulated sum bits [47:0]
    reg        c3;      // carry into bit 48
    reg [63:48] a3, b3;
    reg        e3;

    wire [16:0] sum3_hi = {1'b0, a2[47:32]} + {1'b0, b2[47:32]} + {16'd0, c2};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3 <= 48'd0;
            c3 <= 1'b0;
            a3 <= 16'd0;
            b3 <= 16'd0;
            e3 <= 1'b0;
        end else begin
            s3 <= {sum3_hi[15:0], s2};
            c3 <= sum3_hi[16];
            a3 <= a2[63:48];
            b3 <= b2[63:48];
            e3 <= e2;
        end
    end

    // ------------------------------------------------------------------
    // Stage 4: add bits [63:48], produce final 65-bit result
    // ------------------------------------------------------------------
    wire [16:0] sum4_hi = {1'b0, a3} + {1'b0, b3} + {16'd0, c3};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result <= 65'd0;
            o_en   <= 1'b0;
        end else begin
            result <= {sum4_hi, s3};   // {carry-out, sum[63:0]}
            o_en   <= e3;
        end
    end

endmodule
