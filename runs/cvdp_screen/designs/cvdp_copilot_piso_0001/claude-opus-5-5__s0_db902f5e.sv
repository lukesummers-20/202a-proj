module piso_8bit (
    input  logic clk,
    input  logic rst,        // asynchronous active-LOW reset
    output logic serial_out
);

    logic [7:0] tmp;         // internal parallel data register
    logic [2:0] bit_cnt;     // counts bits shifted out within current byte

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            bit_cnt    <= 3'd0;
            serial_out <= 1'b0;
        end else begin
            // Output MSB first: bit index 7 - bit_cnt
            serial_out <= tmp[3'd7 - bit_cnt];

            if (bit_cnt == 3'd7) begin
                bit_cnt <= 3'd0;
                tmp     <= tmp + 8'd1;   // wraps 8'hFF -> 8'h00 naturally
            end else begin
                bit_cnt <= bit_cnt + 3'd1;
            end
        end
    end

endmodule
