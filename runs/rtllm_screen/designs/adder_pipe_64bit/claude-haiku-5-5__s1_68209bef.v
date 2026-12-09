module adder_pipe_64bit (
    input                clk,
    input                rst_n,
    input                i_en,
    input  [63:0]        adda,
    input  [63:0]        addb,
    output reg [64:0]    result,
    output reg           o_en
);

    // ------------------------------------------------------------------
    // 4-stage pipelined ripple-carry adder.
    // Each stage adds one 16-bit ripple-carry segment, using the carry
    // registered from the previous stage. Latency: 4 clock cycles.
    // ------------------------------------------------------------------

    // Stage 1 registers: operands, low 16-bit sum, carry, enable
    reg [63:0] a1, b1;
    reg [15:0] lo1;
    reg        c1;
    reg        e1;

    // Stage 2 registers: operands, bits [31:0] of sum, carry, enable
    reg [63:0] a2, b2;
    reg [31:0] s2;
    reg        c2;
    reg        e2;

    // Stage 3 registers: operands, bits [47:0] of sum, carry, enable
    reg [63:0] a3, b3;
    reg [47:0] s3;
    reg        c3;
    reg        e3;

    // Combinational ripple segments (17-bit results: 16-bit sum + carry out)
    wire [16:0] seg0 = {1'b0, adda[15:0]}  + {1'b0, addb[15:0]};
    wire [16:0] seg1 = {1'b0, a1[31:16]}   + {1'b0, b1[31:16]}   + {16'd0, c1};
    wire [16:0] seg2 = {1'b0, a2[47:32]}   + {1'b0, b2[47:32]}   + {16'd0, c2};
    wire [16:0] seg3 = {1'b0, a3[63:48]}   + {1'b0, b3[63:48]}   + {16'd0, c3};

    // Stage 1
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a1  <= 64'd0;
            b1  <= 64'd0;
            lo1 <= 16'd0;
            c1  <= 1'b0;
            e1  <= 1'b0;
        end else begin
            a1  <= adda;
            b1  <= addb;
            lo1 <= seg0[15:0];
            c1  <= seg0[16];
            e1  <= i_en;
        end
    end

    // Stage 2
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a2 <= 64'd0;
            b2 <= 64'd0;
            s2 <= 32'd0;
            c2 <= 1'b0;
            e2 <= 1'b0;
        end else begin
            a2 <= a1;
            b2 <= b1;
            s2 <= {seg1[15:0], lo1};
            c2 <= seg1[16];
            e2 <= e1;
        end
    end

    // Stage 3
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a3 <= 64'd0;
            b3 <= 64'd0;
            s3 <= 48'd0;
            c3 <= 1'b0;
            e3 <= 1'b0;
        end else begin
            a3 <= a2;
            b3 <= b2;
            s3 <= {seg2[15:0], s2};
            c3 <= seg2[16];
            e3 <= e2;
        end
    end

    // Stage 4: final segment and output registers
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result <= 65'd0;
            o_en   <= 1'b0;
        end else begin
            result <= {seg3, s3};
            o_en   <= e3;
        end
    end

endmodule
