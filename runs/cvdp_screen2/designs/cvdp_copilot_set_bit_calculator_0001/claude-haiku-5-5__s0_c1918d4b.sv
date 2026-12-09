module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  logic                                 i_bit_in,        // serial bit stream
    input  logic                                 i_clk,           // clock
    input  logic                                 i_ready,         // 1 while the stream is being counted
    input  logic                                 i_rst_n,         // active-low asynchronous reset
    output logic [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);

    logic prev_ready;

    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_set_bit_count <= '0;
            prev_ready      <= 1'b0;
        end else begin
            prev_ready <= i_ready;
            if (i_ready) begin
                if (!prev_ready) begin
                    // Run start: clear count, starting bit is not counted
                    o_set_bit_count <= '0;
                end else if (i_bit_in && (o_set_bit_count != '1)) begin
                    // Saturating increment
                    o_set_bit_count <= o_set_bit_count + 1'b1;
                end
            end
        end
    end

endmodule
