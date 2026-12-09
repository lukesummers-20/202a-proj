module multi_pipe_8bit (
    input              clk,
    input              rst_n,
    input              mul_en_in,
    input      [7:0]   mul_a,
    input      [7:0]   mul_b,
    output             mul_en_out,
    output     [15:0]  mul_out
);

    // ------------------------------------------------------------------
    // Input control: 3-stage enable pipeline
    // Stage 1: input sampled, Stage 2: partial sums, Stage 3: final product
    // ------------------------------------------------------------------
    reg [2:0] mul_en_out_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_en_out_reg <= 3'b000;
        else
            mul_en_out_reg <= {mul_en_out_reg[1:0], mul_en_in};
    end

    assign mul_en_out = mul_en_out_reg[2];

    // ------------------------------------------------------------------
    // Input registers
    // ------------------------------------------------------------------
    reg [7:0] mul_a_reg;
    reg [7:0] mul_b_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mul_a_reg <= 8'd0;
            mul_b_reg <= 8'd0;
        end else if (mul_en_in) begin
            mul_a_reg <= mul_a;
            mul_b_reg <= mul_b;
        end
    end

    // ------------------------------------------------------------------
    // Partial product generation
    // temp[i] = mul_b_reg[i] ? (mul_a_reg << i) : 0   (16-bit wide)
    // ------------------------------------------------------------------
    wire [15:0] temp [0:7];

    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_pp
            assign temp[i] = mul_b_reg[i] ? ({8'd0, mul_a_reg} << i) : 16'd0;
        end
    endgenerate

    // ------------------------------------------------------------------
    // Partial sum calculation (pipeline stage 2)
    // sum_lo: sum of temp[0..3]
    // sum_hi: sum of temp[4..7]
    // ------------------------------------------------------------------
    reg [15:0] sum_lo;
    reg [15:0] sum_hi;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sum_lo <= 16'd0;
            sum_hi <= 16'd0;
        end else begin
            sum_lo <= temp[0] + temp[1] + temp[2] + temp[3];
            sum_hi <= temp[4] + temp[5] + temp[6] + temp[7];
        end
    end

    // ------------------------------------------------------------------
    // Final product calculation (pipeline stage 3)
    // ------------------------------------------------------------------
    reg [15:0] mul_out_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            mul_out_reg <= 16'd0;
        else
            mul_out_reg <= sum_lo + sum_hi;
    end

    // ------------------------------------------------------------------
    // Output assignment
    // ------------------------------------------------------------------
    assign mul_out = mul_en_out ? mul_out_reg : 16'd0;

endmodule
