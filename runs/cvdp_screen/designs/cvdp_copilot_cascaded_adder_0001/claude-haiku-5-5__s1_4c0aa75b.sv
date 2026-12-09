module cascaded_adder #(
    parameter int IN_DATA_WIDTH = 16,
    parameter int IN_DATA_NS    = 4
) (
    input  logic                                                  clk,
    input  logic                                                  rst_n,
    input  logic                                                  i_valid,
    input  logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]                   i_data,
    output logic                                                  o_valid,
    output logic [IN_DATA_WIDTH+$clog2(IN_DATA_NS)-1:0]           o_data
);

    localparam int OUT_WIDTH = IN_DATA_WIDTH + $clog2(IN_DATA_NS);

    // Input registers (cycle 1 of latency)
    logic                                   in_valid_q;
    logic [IN_DATA_WIDTH*IN_DATA_NS-1:0]    in_data_q;

    // Combinational cascaded sum
    logic [OUT_WIDTH-1:0]                   cascade_sum;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_valid_q <= 1'b0;
            in_data_q   <= '0;
        end else begin
            in_valid_q <= i_valid;
            if (i_valid) begin
                in_data_q <= i_data;
            end
        end
    end

    always_comb begin
        cascade_sum = '0;
        for (int i = 0; i < IN_DATA_NS; i++) begin
            cascade_sum = cascade_sum +
                          OUT_WIDTH'(in_data_q[i*IN_DATA_WIDTH +: IN_DATA_WIDTH]);
        end
    end

    // Output registers (cycle 2 of latency)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            o_valid <= 1'b0;
            o_data  <= '0;
        end else begin
            o_valid <= in_valid_q;
            o_data  <= cascade_sum;
        end
    end

endmodule
