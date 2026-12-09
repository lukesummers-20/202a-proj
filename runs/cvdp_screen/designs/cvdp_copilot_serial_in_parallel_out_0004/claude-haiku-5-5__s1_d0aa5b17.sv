module serial_in_parallel_out_8bit (
    input  logic       clk,
    input  logic       serial_in,
    output logic [7:0] parallel_out
);

    // Shift register: on each rising clock edge, shift left and load
    // the serial input into the LSB. The oldest bit (MSB) is shifted out.
    always_ff @(posedge clk) begin
        parallel_out <= {parallel_out[6:0], serial_in};
    end

endmodule
