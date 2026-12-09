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

    // operand delay registers
    reg [47:0] a_d1, b_d1;
    reg [31:0] a_d2, b_d2;
    reg [15:0] a_d3, b_d3;

    // partial sums
    reg [16:0] s1, s2, s3, s4;
    reg [15:0] s1_d1, s1_d2, s1_d3;
    reg [15:0] s2_d1, s2_d2;
    reg [15:0] s3_d1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_d1 <= 48'd0; b_d1 <= 48'd0;
            a_d2 <= 32'd0; b_d2 <= 32'd0;
            a_d3 <= 16'd0; b_d3 <= 16'd0;
            s1 <= 17'd0; s2 <= 17'd0; s3 <= 17'd0; s4 <= 17'd0;
            s1_d1 <= 16'd0; s1_d2 <= 16'd0; s1_d3 <= 16'd0;
            s2_d1 <= 16'd0; s2_d2 <= 16'd0;
            s3_d1 <= 16'd0;
        end else begin
            // stage 1
            s1   <= {1'b0, adda[15:0]} + {1'b0, addb[15:0]};
            a_d1 <= adda[63:16];
            b_d1 <= addb[63:16];

            // stage 2
            s2    <= {1'b0, a_d1[15:0]} + {1'b0, b_d1[15:0]} + {16'd0, s1[16]};
            s1_d1 <= s1[15:0];
            a_d2  <= a_d1[47:16];
            b_d2  <= b_d1[47:16];

            // stage 3
            s3    <= {1'b0, a_d2[15:0]} + {1'b0, b_d2[15:0]} + {16'd0, s2[16]};
            s1_d2 <= s1_d1;
            s2_d1 <= s2[15:0];
            a_d3  <= a_d2[31:16];
            b_d3  <= b_d2[31:16];

            // stage 4
            s4    <= {1'b0, a_d3} + {1'b0, b_d3} + {16'd0, s3[16]};
            s1_d3 <= s1_d2;
            s2_d2 <= s2_d1;
            s3_d1 <= s3[15:0];
        end
    end

    assign result = {s4, s3_d1, s2_d2, s1_d3};

endmodule
