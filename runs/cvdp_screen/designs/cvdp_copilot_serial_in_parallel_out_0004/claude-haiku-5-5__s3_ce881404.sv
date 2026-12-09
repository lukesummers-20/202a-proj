module serial_in_parallel_out_8bit (
    input  logic       clk,
    input  logic       serial_in,
    output logic [7:0] parallel_out
);

    // Shift register: on each rising clock edge, the register shifts left
    // by one bit and the new serial bit enters at the LSB. The MSB is
    // discarded once the register is full. No reset is applied, so the
    // initial content is unknown (x) until data has been shifted in.
    always_ff @(posedge clk) begin
        parallel_out <= {parallel_out[6:0], serial_in};
    end

endmodule
