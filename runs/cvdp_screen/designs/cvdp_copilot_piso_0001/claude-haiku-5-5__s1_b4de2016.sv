module piso_8bit (
    input  logic clk,      // Positive-edge clock, 50:50 duty cycle
    input  logic rst,      // Asynchronous active-LOW reset
    output logic serial_out
);

    // Internal 8-bit pattern register (value being transmitted)
    logic [7:0] tmp;
    // Shift register that serialises tmp MSB-first
    logic [7:0] shreg;
    // Bit counter: counts clocks within each 8-clock block
    logic [2:0] cnt;

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            shreg      <= 8'b0000_0001;
            cnt        <= 3'd0;
            serial_out <= 1'b0;
        end
        else begin
            // Output the current MSB of the shift register
            serial_out <= shreg[7];

            if (cnt == 3'd7) begin
                // End of an 8-bit block: increment pattern and reload shifter
                cnt   <= 3'd0;
                tmp   <= tmp + 8'd1;
                shreg <= tmp + 8'd1;
            end
            else begin
                // Shift left to present the next MSB
                cnt   <= cnt + 3'd1;
                shreg <= {shreg[6:0], 1'b0};
            end
        end
    end

endmodule
