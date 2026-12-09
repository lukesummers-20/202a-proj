module cascaded_adder #(
    parameter IN_DATA_WIDTH = 16,
    parameter IN_DATA_NS    = 4
) (
    input  logic                                              clk,
    input  logic                                              rst_n,
    input  logic                                              i_valid,
    input  logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]               i_data,
    output logic                                              o_valid,
    output logic [IN_DATA_WIDTH+$clog2(IN_DATA_NS)-1:0]       o_data
);

    localparam int OUT_W = IN_DATA_WIDTH + $clog2(IN_DATA_NS);

    // Stage 1: input registers
    logic                                  in_valid;
    logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]   in_data;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_valid <= 1'b0;
            in_data  <= '0;
        end else begin
            in_valid <= i_valid;
            if (i_valid) begin
                in_data <= i_data;
            end
        end
    end

    // Cascaded combinational adder chain
    logic [OUT_W-1:0] partial_sum [0:IN_DATA_NS];

    assign partial_sum[0] = '0;

    genvar gi;
    generate
        for (gi = 0; gi < IN_DATA_NS; gi++) begin : g_cascade
            assign partial_sum[gi+1] = partial_sum[gi]
                + OUT_W'(in_data[gi*IN_DATA_WIDTH +: IN_DATA_WIDTH]);
        end
    endgenerate

    logic [OUT_W-1:0] cascade_sum;
    assign cascade_sum = partial_sum[IN_DATA_NS];

    // Stage 2: output registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_valid <= 1'b0;
            o_data  <= '0;
        end else begin
            o_valid <= in_valid;
            if (in_valid) begin
                o_data <= cascade_sum;
            end
        end
    end

endmodule
