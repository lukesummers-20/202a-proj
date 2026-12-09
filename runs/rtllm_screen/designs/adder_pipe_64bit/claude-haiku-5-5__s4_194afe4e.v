module adder_pipe_64bit (
    input         clk,
    input         rst_n,
    input         i_en,
    input  [63:0] adda,
    input  [63:0] addb,
    output reg [64:0] result,
    output reg        o_en
);

    // ------------------------------------------------------------------
    // Stage 1: add bits [15:0]
    // ------------------------------------------------------------------
    wire [16:0] t1 = {1'b0, adda[15:0]} + {1'b0, addb[15:0]};

    reg [15:0] s1_lo;    // sum bits [15:0]
    reg        s1_c;     // carry into bit 16
    reg [47:0] s1_a;     // remaining operand A bits [63:16]
    reg [47:0] s1_b;     // remaining operand B bits [63:16]
    reg        s1_en;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_lo <= 16'd0;
            s1_c  <= 1'b0;
            s1_a  <= 48'd0;
            s1_b  <= 48'd0;
            s1_en <= 1'b0;
        end else begin
            s1_lo <= t1[15:0];
            s1_c  <= t1[16];
            s1_a  <= adda[63:16];
            s1_b  <= addb[63:16];
            s1_en <= i_en;
        end
    end

    // ------------------------------------------------------------------
    // Stage 2: add bits [31:16]
    // ------------------------------------------------------------------
    wire [16:0] t2 = {1'b0, s1_a[15:0]} + {1'b0, s1_b[15:0]} + {16'd0, s1_c};

    reg [31:0] s2_lo;    // sum bits [31:0]
    reg        s2_c;
    reg [31:0] s2_a;     // operand A bits [63:32]
    reg [31:0] s2_b;     // operand B bits [63:32]
    reg        s2_en;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_lo <= 32'd0;
            s2_c  <= 1'b0;
            s2_a  <= 32'd0;
            s2_b  <= 32'd0;
            s2_en <= 1'b0;
        end else begin
            s2_lo <= {t2[15:0], s1_lo};
            s2_c  <= t2[16];
            s2_a  <= s1_a[47:16];
            s2_b  <= s1_b[47:16];
            s2_en <= s1_en;
        end
    end

    // ------------------------------------------------------------------
    // Stage 3: add bits [47:32]
    // ------------------------------------------------------------------
    wire [16:0] t3 = {1'b0, s2_a[15:0]} + {1'b0, s2_b[15:0]} + {16'd0, s2_c};

    reg [47:0] s3_lo;    // sum bits [47:0]
    reg        s3_c;
    reg [15:0] s3_a;     // operand A bits [63:48]
    reg [15:0] s3_b;     // operand B bits [63:48]
    reg        s3_en;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_lo <= 48'd0;
            s3_c  <= 1'b0;
            s3_a  <= 16'd0;
            s3_b  <= 16'd0;
            s3_en <= 1'b0;
        end else begin
            s3_lo <= {t3[15:0], s2_lo};
            s3_c  <= t3[16];
            s3_a  <= s2_a[31:16];
            s3_b  <= s2_b[31:16];
            s3_en <= s2_en;
        end
    end

    // ------------------------------------------------------------------
    // Stage 4: add bits [63:48] and produce final result
    // ------------------------------------------------------------------
    wire [16:0] t4 = {1'b0, s3_a} + {1'b0, s3_b} + {16'd0, s3_c};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            result <= 65'd0;
            o_en   <= 1'b0;
        end else begin
            result <= {t4[16], t4[15:0], s3_lo};
            o_en   <= s3_en;
        end
    end

endmodule
