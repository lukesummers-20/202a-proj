module adder_pipe_64bit (
    input              clk,
    input              rst_n,
    input              i_en,
    input      [63:0]  adda,
    input      [63:0]  addb,
    output     [64:0]  result,
    output reg         o_en
);

    // enable pipeline
    reg i_en_d1, i_en_d2, i_en_d3;

    // stage 1 registers
    reg [15:0] s1_sum;
    reg        s1_c;
    reg [47:0] s1_a, s1_b;

    // stage 2 registers
    reg [31:0] s2_sum;
    reg        s2_c;
    reg [31:0] s2_a, s2_b;

    // stage 3 registers
    reg [47:0] s3_sum;
    reg        s3_c;
    reg [15:0] s3_a, s3_b;

    // stage 4 registers
    reg [63:0] s4_sum;
    reg        s4_c;

    // enable signal pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            i_en_d1 <= 1'b0;
            i_en_d2 <= 1'b0;
            i_en_d3 <= 1'b0;
            o_en    <= 1'b0;
        end else begin
            i_en_d1 <= i_en;
            i_en_d2 <= i_en_d1;
            i_en_d3 <= i_en_d2;
            o_en    <= i_en_d3;
        end
    end

    // stage 1: bits [15:0]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_sum <= 16'd0;
            s1_c   <= 1'b0;
            s1_a   <= 48'd0;
            s1_b   <= 48'd0;
        end else begin
            {s1_c, s1_sum} <= {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
            s1_a <= adda[63:16];
            s1_b <= addb[63:16];
        end
    end

    // stage 2: bits [31:16]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_sum <= 32'd0;
            s2_c   <= 1'b0;
            s2_a   <= 32'd0;
            s2_b   <= 32'd0;
        end else begin
            {s2_c, s2_sum[31:16]} <= {1'b0, s1_a[15:0]} + {1'b0, s1_b[15:0]} + {16'd0, s1_c};
            s2_sum[15:0] <= s1_sum;
            s2_a <= s1_a[47:16];
            s2_b <= s1_b[47:16];
        end
    end

    // stage 3: bits [47:32]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_sum <= 48'd0;
            s3_c   <= 1'b0;
            s3_a   <= 16'd0;
            s3_b   <= 16'd0;
        end else begin
            {s3_c, s3_sum[47:32]} <= {1'b0, s2_a[15:0]} + {1'b0, s2_b[15:0]} + {16'd0, s2_c};
            s3_sum[31:0] <= s2_sum;
            s3_a <= s2_a[31:16];
            s3_b <= s2_b[31:16];
        end
    end

    // stage 4: bits [63:48]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s4_sum <= 64'd0;
            s4_c   <= 1'b0;
        end else begin
            {s4_c, s4_sum[63:48]} <= {1'b0, s3_a} + {1'b0, s3_b} + {16'd0, s3_c};
            s4_sum[47:0] <= s3_sum;
        end
    end

    assign result = {s4_c, s4_sum};

endmodule
