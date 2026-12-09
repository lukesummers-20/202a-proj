module piso_8bit (
    input  logic clk,         // Positive-edge clock (50:50 duty cycle)
    input  logic rst,         // Asynchronous active-LOW reset
    output logic serial_out   // 1-bit serial output, MSB-first
);

    // 8-bit pattern register: holds the current 8-bit value being serialized
    logic [7:0] tmp;
    // Bit counter: selects which bit of tmp is output in the current clock (0..7)
    logic [2:0] cnt;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;   // Initial pattern
            cnt        <= 3'd0;
            serial_out <= 1'b0;           // Keep output LOW during reset
        end
        else begin
            // Serialize MSB first: bit index goes 7,6,...,0
            serial_out <= tmp[3'd7 - cnt];

            cnt <= cnt + 3'd1;

            // After the 8th bit of the current pattern, increment tmp
            // (8'hFF + 1 wraps naturally to 8'h00)
            if (cnt == 3'd7)
                tmp <= tmp + 8'd1;
        end
    end

endmodule
