module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  logic                                 i_bit_in,        // serial bit stream
    input  logic                                 i_clk,           // clock
    input  logic                                 i_ready,         // 1 while the stream is being counted
    input  logic                                 i_rst_n,         // active-low asynchronous reset
    output logic [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);

    logic ready_q;   // i_ready sampled at the previous rising edge
    logic start;     // run-starting edge
    logic at_max;    // count has reached saturation value

    assign start  = i_ready & ~ready_q;
    assign at_max = (o_set_bit_count == {p_max_set_bit_count_width{1'b1}});

    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            ready_q        <= 1'b0;
            o_set_bit_count <= '0;
        end else begin
            ready_q <= i_ready;
            if (start) begin
                o_set_bit_count <= '0;
            end else if (i_ready) begin
                if (i_bit_in && !at_max) begin
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
            // i_ready == 0: hold value
        end
    end

endmodule
