module piso_8bit (
    input  logic clk,
    input  logic rst,        // asynchronous active-LOW reset
    output logic serial_out
);

    logic [7:0] tmp;    // internal parallel data register
    logic [2:0] count;  // bit index counter (0..7), 0 => MSB

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            count      <= 3'd0;
            serial_out <= 1'b0;
        end else begin
            // Transmit MSB first: count 0 -> tmp[7], count 7 -> tmp[0]
            serial_out <= tmp[3'd7 - count];

            if (count == 3'd7) begin
                count <= 3'd0;
                tmp   <= tmp + 8'd1;   // wraps 8'hFF -> 8'h00
            end else begin
                count <= count + 3'd1;
            end
        end
    end

endmodule
