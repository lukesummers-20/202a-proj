module piso_8bit (
    input  logic clk,
    input  logic rst,        // asynchronous active-LOW reset
    output logic serial_out
);

    logic [7:0] tmp;         // current parallel value being serialized
    logic [2:0] bit_cnt;     // bit index counter (0..7), MSB first

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            bit_cnt    <= 3'd0;
            serial_out <= 1'b0;
        end else begin
            // Output bits MSB -> LSB
            serial_out <= tmp[3'd7 - bit_cnt];
            bit_cnt    <= bit_cnt + 3'd1;

            // After the 8th bit (LSB) is sent, load the next incremented value
            if (bit_cnt == 3'd7) begin
                tmp <= tmp + 8'd1;   // wraps 8'hFF -> 8'h00 naturally
            end
        end
    end

endmodule
