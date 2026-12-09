module cascaded_adder #(
    parameter int IN_DATA_WIDTH = 16,
    parameter int IN_DATA_NS    = 4
) (
    input  logic                                                        clk,
    input  logic                                                        rst_n,
    input  logic                                                        i_valid,
    input  logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]                         i_data,
    output logic                                                        o_valid,
    output logic [IN_DATA_WIDTH+$clog2(IN_DATA_NS)-1:0]                 o_data
);

    localparam int OUT_DATA_WIDTH = IN_DATA_WIDTH + $clog2(IN_DATA_NS);

    // Stage 1: input registers
    logic                                   in_valid;
    logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]    in_data;

    // Combinational cascaded adder chain
    logic [OUT_DATA_WIDTH-1:0]              cascade_sum [0:IN_DATA_NS-1];

    always_comb begin
        cascade_sum[0] = '0;
        for (int i = 0; i < IN_DATA_NS; i++) begin
            if (i == 0) begin
                cascade_sum[i] = OUT_DATA_WIDTH'(in_data[IN_DATA_WIDTH-1:0]);
            end else begin
                cascade_sum[i] = cascade_sum[i-1]
                               + OUT_DATA_WIDTH'(in_data[i*IN_DATA_WIDTH +: IN_DATA_WIDTH]);
            end
        end
    end

    // Stage 1 register: latch input data on valid
    // Stage 2 register: latch cumulative sum and valid
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_valid <= 1'b0;
            in_data  <= '0;
            o_valid  <= 1'b0;
            o_data   <= '0;
        end else begin
            in_valid <= i_valid;
            if (i_valid) begin
                in_data <= i_data;
            end

            o_valid <= in_valid;
            if (in_valid) begin
                o_data <= cascade_sum[IN_DATA_NS-1];
            end
        end
    end

endmodule
