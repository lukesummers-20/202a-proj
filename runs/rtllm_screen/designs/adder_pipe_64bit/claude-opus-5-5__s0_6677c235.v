module adder_pipe_64bit (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         i_en,
    input  wire [63:0]  adda,
    input  wire [63:0]  addb,
    output wire [64:0]  result,
    output reg          o_en
);

    // enable pipeline
    reg en_s1, en_s2, en_s3;

    // stage 1 registers
    reg [16:0] sum1;               // bits [15:0] + carry
    reg [47:0] a_s1, b_s1;         // remaining upper bits

    // stage 2 registers
    reg [15:0] sum2_lo;
    reg [16:0] sum2;               // bits [31:16] + carry
    reg [31:0] a_s2, b_s2;

    // stage 3 registers
    reg [31:0] sum3_lo;
    reg [16:0] sum3;               // bits [47:32] + carry
    reg [15:0] a_s3, b_s3;

    // stage 4 registers
    reg [47:0] sum4_lo;
    reg [16:0] sum4;               // bits [63:48] + carry

    // stage 1
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum1  <= 17'd0;
            a_s1  <= 48'd0;
            b_s1  <= 48'd0;
            en_s1 <= 1'b0;
        end else begin
            sum1  <= {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
            a_s1  <= adda[63:16];
            b_s1  <= addb[63:16];
            en_s1 <= i_en;
        end
    end

    // stage 2
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum2_lo <= 16'd0;
            sum2    <= 17'd0;
            a_s2    <= 32'd0;
            b_s2    <= 32'd0;
            en_s2   <= 1'b0;
        end else begin
            sum2_lo <= sum1[15:0];
            sum2    <= {1'b0, a_s1[15:0]} + {1'b0, b_s1[15:0]} + {16'd0, sum1[16]};
            a_s2    <= a_s1[47:16];
            b_s2    <= b_s1[47:16];
            en_s2   <= en_s1;
        end
    end

    // stage 3
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum3_lo <= 32'd0;
            sum3    <= 17'd0;
            a_s3    <= 16'd0;
            b_s3    <= 16'd0;
            en_s3   <= 1'b0;
        end else begin
            sum3_lo <= {sum2[15:0], sum2_lo};
            sum3    <= {1'b0, a_s2[15:0]} + {1'b0, b_s2[15:0]} + {16'd0, sum2[16]};
            a_s3    <= a_s2[31:16];
            b_s3    <= b_s2[31:16];
            en_s3   <= en_s2;
        end
    end

    // stage 4
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum4_lo <= 48'd0;
            sum4    <= 17'd0;
            o_en    <= 1'b0;
        end else begin
            sum4_lo <= {sum3[15:0], sum3_lo};
            sum4    <= {1'b0, a_s3} + {1'b0, b_s3} + {16'd0, sum3[16]};
            o_en    <= en_s3;
        end
    end

    assign result = {sum4, sum4_lo};

endmodule
