module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8
)(
    input  wire                                   i_clk,
    input  wire                                   i_rst_n,
    input  wire                                   i_ready,
    input  wire                                   i_bit_in,
    output reg  [p_max_set_bit_count_width-1:0]   o_set_bit_count
);

    localparam [p_max_set_bit_count_width-1:0] MAX_COUNT = {p_max_set_bit_count_width{1'b1}};

    reg ready_d;     // registered copy of i_ready for edge detection
    reg ignore_bit;  // flags the first bit after i_ready rises

    wire ready_rise = i_ready & ~ready_d;

    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
            ready_d         <= 1'b1;   // no rising edge is detected immediately after reset
            ignore_bit      <= 1'b0;
        end else begin
            ready_d <= i_ready;

            if (ready_rise) begin
                // i_ready asserted again: restart count, ignore the first bit
                o_set_bit_count <= {p_max_set_bit_count_width{1'b0}};
                ignore_bit      <= 1'b1;
            end else if (i_ready) begin
                if (ignore_bit) begin
                    ignore_bit <= 1'b0;
                end else if (i_bit_in && (o_set_bit_count != MAX_COUNT)) begin
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
            // i_ready low: count is held
        end
    end

endmodule
