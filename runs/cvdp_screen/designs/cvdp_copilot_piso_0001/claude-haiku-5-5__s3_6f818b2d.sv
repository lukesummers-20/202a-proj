module piso_8bit (
    input  logic clk,         // Positive-edge clock, 50:50 duty cycle
    input  logic rst,         // Asynchronous active-LOW reset
    output logic serial_out   // 1-bit serial output, MSB-first
);

    logic [7:0] tmp;          // Current 8-bit pattern value
    logic [7:0] shreg;        // Parallel-load shift register (PISO core)
    logic [2:0] cnt;          // Bit counter within each 8-clock group

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp   <= 8'b0000_0001;   // Initial pattern
            shreg <= 8'b0000_0001;   // First pattern loaded into shift register
            cnt   <= 3'd0;
        end
        else begin
            cnt <= cnt + 3'd1;
            if (cnt == 3'd7) begin
                // End of 8-bit group: increment pattern (wraps 1111_1111 -> 0000_0000)
                // and parallel-load the new pattern into the shift register
                tmp   <= tmp + 8'd1;
                shreg <= tmp + 8'd1;
            end
            else begin
                // Shift left so MSB is presented next
                shreg <= {shreg[6:0], 1'b0};
            end
        end
    end

    // Output MSB of shift register while reset is inactive; hold LOW during reset
    assign serial_out = rst ? shreg[7] : 1'b0;

endmodule
