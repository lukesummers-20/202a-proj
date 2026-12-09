module adder_pipe_64bit
#(
    parameter DATA_WIDTH = 64,
    parameter STG_WIDTH  = 16
)
(
    input                       clk,
    input                       rst_n,
    input                       i_en,
    input      [DATA_WIDTH-1:0] adda,
    input      [DATA_WIDTH-1:0] addb,
    output     [DATA_WIDTH:0]   result,
    output reg                  o_en
);

    // enable pipeline
    reg stage1, stage2, stage3;

    // operand slices
    wire [STG_WIDTH-1:0] a1 = adda[15:0];
    wire [STG_WIDTH-1:0] b1 = addb[15:0];
    wire [STG_WIDTH-1:0] a2 = adda[31:16];
    wire [STG_WIDTH-1:0] b2 = addb[31:16];
    wire [STG_WIDTH-1:0] a3 = adda[47:32];
    wire [STG_WIDTH-1:0] b3 = addb[47:32];
    wire [STG_WIDTH-1:0] a4 = adda[63:48];
    wire [STG_WIDTH-1:0] b4 = addb[63:48];

    // delayed operand registers
    reg [STG_WIDTH-1:0] a2_ff1, b2_ff1;
    reg [STG_WIDTH-1:0] a3_ff1, b3_ff1, a3_ff2, b3_ff2;
    reg [STG_WIDTH-1:0] a4_ff1, b4_ff1, a4_ff2, b4_ff2, a4_ff3, b4_ff3;

    // partial sums (with carry out)
    reg [STG_WIDTH:0] s1, s2, s3, s4;

    // delayed partial sums
    reg [STG_WIDTH-1:0] s1_ff1, s1_ff2, s1_ff3;
    reg [STG_WIDTH-1:0] s2_ff1, s2_ff2;
    reg [STG_WIDTH-1:0] s3_ff1;

    // enable pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stage1 <= 1'b0;
            stage2 <= 1'b0;
            stage3 <= 1'b0;
            o_en   <= 1'b0;
        end else begin
            stage1 <= i_en;
            stage2 <= stage1;
            stage3 <= stage2;
            o_en   <= stage3;
        end
    end

    // operand delay pipeline
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a2_ff1 <= 0; b2_ff1 <= 0;
            a3_ff1 <= 0; b3_ff1 <= 0;
            a3_ff2 <= 0; b3_ff2 <= 0;
            a4_ff1 <= 0; b4_ff1 <= 0;
            a4_ff2 <= 0; b4_ff2 <= 0;
            a4_ff3 <= 0; b4_ff3 <= 0;
        end else begin
            a2_ff1 <= a2;     b2_ff1 <= b2;
            a3_ff1 <= a3;     b3_ff1 <= b3;
            a3_ff2 <= a3_ff1; b3_ff2 <= b3_ff1;
            a4_ff1 <= a4;     b4_ff1 <= b4;
            a4_ff2 <= a4_ff1; b4_ff2 <= b4_ff1;
            a4_ff3 <= a4_ff2; b4_ff3 <= b4_ff2;
        end
    end

    // stage 1
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s1 <= 0;
        else        s1 <= a1 + b1;
    end

    // stage 2
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s2 <= 0;
        else        s2 <= a2_ff1 + b2_ff1 + s1[STG_WIDTH];
    end

    // stage 3
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s3 <= 0;
        else        s3 <= a3_ff2 + b3_ff2 + s2[STG_WIDTH];
    end

    // stage 4
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) s4 <= 0;
        else        s4 <= a4_ff3 + b4_ff3 + s3[STG_WIDTH];
    end

    // partial sum alignment
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_ff1 <= 0; s1_ff2 <= 0; s1_ff3 <= 0;
            s2_ff1 <= 0; s2_ff2 <= 0;
            s3_ff1 <= 0;
        end else begin
            s1_ff1 <= s1[STG_WIDTH-1:0];
            s1_ff2 <= s1_ff1;
            s1_ff3 <= s1_ff2;
            s2_ff1 <= s2[STG_WIDTH-1:0];
            s2_ff2 <= s2_ff1;
            s3_ff1 <= s3[STG_WIDTH-1:0];
        end
    end

    assign result = {s4, s3_ff1, s2_ff2, s1_ff3};

endmodule
