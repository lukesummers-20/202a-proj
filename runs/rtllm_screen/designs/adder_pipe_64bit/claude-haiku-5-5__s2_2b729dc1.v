module adder_pipe_64bit (
    input          clk,
    input          rst_n,
    input          i_en,
    input  [63:0]  adda,
    input  [63:0]  addb,
    output reg [64:0] result,
    output reg     o_en
);

    // ------------------------------------------------------------------
    // 4-stage pipelined ripple-carry adder, 16 bits per stage.
    // Stage 1: bits [15:0]   -> carry c1
    // Stage 2: bits [31:16]  -> carry c2
    // Stage 3: bits [47:32]  -> carry c3
    // Stage 4: bits [63:48]  -> carry out (result[64])
    // Latency: 4 clock cycles from i_en/operands to result/o_en.
    // ------------------------------------------------------------------

    // Stage 1 pipeline registers
    reg  [15:0] s1_sum;     // low 16-bit sum
    reg  [47:0] s1_a;       // remaining operand A bits [63:16]
    reg  [47:0] s1_b;       // remaining operand B bits [63:16]
    reg         s1_c;       // carry into bit 16
    reg         s1_v;       // valid

    // Stage 2 pipeline registers
    reg  [31:0] s2_sum;
    reg  [31:0] s2_a;
    reg  [31:0] s2_b;
    reg         s2_c;
    reg         s2_v;

    // Stage 3 pipeline registers
    reg  [47:0] s3_sum;
    reg  [15:0] s3_a;
    reg  [15:0] s3_b;
    reg         s3_c;
    reg         s3_v;

    // Combinational ripple-carry slices
    wire [16:0] add_s1 = {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
    wire [16:0] add_s2 = {1'b0, s1_a[15:0]} + {1'b0, s1_b[15:0]} + {16'd0, s1_c};
    wire [16:0] add_s3 = {1'b0, s2_a[15:0]} + {1'b0, s2_b[15:0]} + {16'd0, s2_c};
    wire [16:0] add_s4 = {1'b0, s3_a[15:0]} + {1'b0, s3_b[15:0]} + {16'd0, s3_c};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_sum <= 16'd0;
            s1_a   <= 48'd0;
            s1_b   <= 48'd0;
            s1_c   <= 1'b0;
            s1_v   <= 1'b0;

            s2_sum <= 32'd0;
            s2_a   <= 32'd0;
            s2_b   <= 32'd0;
            s2_c   <= 1'b0;
            s2_v   <= 1'b0;

            s3_sum <= 48'd0;
            s3_a   <= 16'd0;
            s3_b   <= 16'd0;
            s3_c   <= 1'b0;
            s3_v   <= 1'b0;

            result <= 65'd0;
            o_en   <= 1'b0;
        end else begin
            // Stage 1: add bits [15:0], forward upper operands
            s1_sum <= add_s1[15:0];
            s1_c   <= add_s1[16];
            s1_a   <= adda[63:16];
            s1_b   <= addb[63:16];
            s1_v   <= i_en;

            // Stage 2: add bits [31:16]
            s2_sum <= {add_s2[15:0], s1_sum};
            s2_c   <= add_s2[16];
            s2_a   <= s1_a[47:16];
            s2_b   <= s1_b[47:16];
            s2_v   <= s1_v;

            // Stage 3: add bits [47:32]
            s3_sum <= {add_s3[15:0], s2_sum};
            s3_c   <= add_s3[16];
            s3_a   <= s2_a[31:16];
            s3_b   <= s2_b[31:16];
            s3_v   <= s2_v;

            // Stage 4: add bits [63:48], produce final result
            result <= {add_s4[16], add_s4[15:0], s3_sum};
            o_en   <= s3_v;
        end
    end

endmodule
