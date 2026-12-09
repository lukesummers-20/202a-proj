module serial_in_parallel_out_8bit (
    input  logic       clk,
    input  logic       serial_in,
    output logic [7:0] parallel_out
);

    // Shift left on each rising clock edge; new serial bit enters at the LSB
    // and the MSB is shifted out. The register starts as unknown (x) until
    // data is shifted in.
    always_ff @(posedge clk) begin
        parallel_out <= {parallel_out[6:0], serial_in};
    end

endmodule
