module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
)(
    input  wire                                 i_bit_in,
    input  wire                                 i_clk,
    input  wire                                 i_ready,
    input  wire                                 i_rst_n,
    output reg  [p_max_set_bit_count_width-1:0] o_set_bit_count
);

    localparam [p_max_set_bit_count_width-1:0] MAX_COUNT = {p_max_set_bit_count_width{1'b1}};

    reg r_ready_d;

    // Registered version of i_ready for rising-edge detection
    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n)
            r_ready_d <= 1'b0;
        else
            r_ready_d <= i_ready;
    end

    wire w_ready_rise = i_ready & ~r_ready_d;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
        end else if (w_ready_rise) begin
            // New counting session: clear count, first bit is ignored
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
        end else if (i_ready) begin
            if (i_bit_in && (o_set_bit_count != MAX_COUNT))
                o_set_bit_count <= o_set_bit_count + 1'b1;
        end
        // else: hold value when i_ready is low
    end

endmodule
