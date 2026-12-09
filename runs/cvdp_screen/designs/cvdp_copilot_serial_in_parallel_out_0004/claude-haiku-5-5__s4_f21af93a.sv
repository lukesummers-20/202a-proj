module serial_in_parallel_out_8bit (
    input  logic       clk,
    input  logic       serial_in,
    output logic [7:0] parallel_out
);

    // Shift register: on each rising clock edge, the register shifts left
    // (MSB is shifted out) and the new serial bit enters at the LSB.
    // No reset is applied, so parallel_out starts as x until data is shifted in.
    always_ff @(posedge clk) begin
        parallel_out <= {parallel_out[6:0], serial_in};
    end

endmodule
