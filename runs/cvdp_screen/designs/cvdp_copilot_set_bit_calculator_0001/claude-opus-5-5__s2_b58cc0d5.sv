module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
) (
    input  wire                                  i_clk,
    input  wire                                  i_rst_n,
    input  wire                                  i_ready,
    input  wire                                  i_bit_in,
    output reg  [p_max_set_bit_count_width-1:0]  o_set_bit_count
);

    localparam [p_max_set_bit_count_width-1:0] LP_MAX_COUNT = {p_max_set_bit_count_width{1'b1}};

    reg r_ready_d;

    wire w_ready_rise = i_ready & ~r_ready_d;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_ready_d       <= 1'b0;
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
        end else begin
            r_ready_d <= i_ready;
            if (w_ready_rise) begin
                // Rising edge of ready: clear count, first bit ignored
                o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            end else if (i_ready && i_bit_in && (o_set_bit_count != LP_MAX_COUNT)) begin
                o_set_bit_count <= o_set_bit_count + 1'b1;
            end
        end
    end

endmodule
