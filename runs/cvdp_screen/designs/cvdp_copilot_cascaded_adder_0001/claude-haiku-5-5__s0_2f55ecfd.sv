module cascaded_adder #(
    parameter int IN_DATA_WIDTH = 16,
    parameter int IN_DATA_NS    = 4
)(
    input  logic                                          clk,
    input  logic                                          rst_n,
    input  logic                                          i_valid,
    input  logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]           i_data,
    output logic                                          o_valid,
    output logic [IN_DATA_WIDTH+$clog2(IN_DATA_NS)-1:0]   o_data
);

    localparam int OUT_WIDTH = IN_DATA_WIDTH + $clog2(IN_DATA_NS);

    // Stage 1: input registers
    logic                                       in_valid_q;
    logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]        in_data_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_valid_q <= 1'b0;
            in_data_q  <= '0;
        end else begin
            in_valid_q <= i_valid;
            if (i_valid) begin
                in_data_q <= i_data;
            end
        end
    end

    // Cascaded combinational summation
    logic [OUT_WIDTH-1:0] chain [0:IN_DATA_NS];
    logic [OUT_WIDTH-1:0] sum_comb;

    always_comb begin
        chain[0] = '0;
        for (int k = 0; k < IN_DATA_NS; k++) begin
            chain[k+1] = chain[k] +
                         {{(OUT_WIDTH-IN_DATA_WIDTH){1'b0}},
                          in_data_q[k*IN_DATA_WIDTH +: IN_DATA_WIDTH]};
        end
        sum_comb = chain[IN_DATA_NS];
    end

    // Stage 2: output registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_valid <= 1'b0;
            o_data  <= '0;
        end else begin
            o_valid <= in_valid_q;
            if (in_valid_q) begin
                o_data <= sum_comb;
            end
        end
    end

endmodule
