module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  logic                                 i_bit_in,        // serial bit stream
    input  logic                                 i_clk,           // clock
    input  logic                                 i_ready,         // 1 while the stream is being counted
    input  logic                                 i_rst_n,         // active-low asynchronous reset
    output logic [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);

    logic ready_prev;

    localparam logic [p_max_set_bit_count_width-1:0] MAX_COUNT = '1;

    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= '0;
            ready_prev      <= 1'b0;
        end else begin
            ready_prev <= i_ready;
            if (i_ready) begin
                if (!ready_prev) begin
                    // Run start edge: clear count, this bit is not counted
                    o_set_bit_count <= '0;
                end else if (i_bit_in && (o_set_bit_count != MAX_COUNT)) begin
                    // Subsequent edges of the run: count 1 bits with saturation
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
        end
    end

endmodule
