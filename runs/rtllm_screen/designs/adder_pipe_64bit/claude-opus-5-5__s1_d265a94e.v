module adder_pipe_64bit (
    input             clk,
    input             rst_n,
    input             i_en,
    input      [63:0] adda,
    input      [63:0] addb,
    output     [64:0] result,
    output reg        o_en
);

    // enable pipeline
    reg en_d1, en_d2, en_d3;

    // stage 1 registers
    reg [15:0] sum1_s1;
    reg        c1;
    reg [47:0] a_s1, b_s1;

    // stage 2 registers
    reg [31:0] sum_s2;
    reg        c2;
    reg [31:0] a_s2, b_s2;

    // stage 3 registers
    reg [47:0] sum_s3;
    reg        c3;
    reg [15:0] a_s3, b_s3;

    // stage 4 registers
    reg [63:0] sum_s4;
    reg        c4;

    // enable delay chain
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            en_d1 <= 1'b0;
            en_d2 <= 1'b0;
            en_d3 <= 1'b0;
            o_en  <= 1'b0;
        end else begin
            en_d1 <= i_en;
            en_d2 <= en_d1;
            en_d3 <= en_d2;
            o_en  <= en_d3;
        end
    end

    // stage 1: bits [15:0]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum1_s1 <= 16'd0;
            c1      <= 1'b0;
            a_s1    <= 48'd0;
            b_s1    <= 48'd0;
        end else begin
            {c1, sum1_s1} <= {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
            a_s1 <= adda[63:16];
            b_s1 <= addb[63:16];
        end
    end

    // stage 2: bits [31:16]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_s2 <= 32'd0;
            c2     <= 1'b0;
            a_s2   <= 32'd0;
            b_s2   <= 32'd0;
        end else begin
            {c2, sum_s2[31:16]} <= {1'b0, a_s1[15:0]} + {1'b0, b_s1[15:0]} + {16'd0, c1};
            sum_s2[15:0] <= sum1_s1;
            a_s2 <= a_s1[47:16];
            b_s2 <= b_s1[47:16];
        end
    end

    // stage 3: bits [47:32]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_s3 <= 48'd0;
            c3     <= 1'b0;
            a_s3   <= 16'd0;
            b_s3   <= 16'd0;
        end else begin
            {c3, sum_s3[47:32]} <= {1'b0, a_s2[15:0]} + {1'b0, b_s2[15:0]} + {16'd0, c2};
            sum_s3[31:0] <= sum_s2;
            a_s3 <= a_s2[31:16];
            b_s3 <= b_s2[31:16];
        end
    end

    // stage 4: bits [63:48]
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_s4 <= 64'd0;
            c4     <= 1'b0;
        end else begin
            {c4, sum_s4[63:48]} <= {1'b0, a_s3} + {1'b0, b_s3} + {16'd0, c3};
            sum_s4[47:0] <= sum_s3;
        end
    end

    assign result = {c4, sum_s4};

endmodule
