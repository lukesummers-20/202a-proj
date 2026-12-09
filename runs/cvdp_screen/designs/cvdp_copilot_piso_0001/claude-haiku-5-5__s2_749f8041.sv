module piso_8bit (
    input  logic clk,        // Clock, data moves on positive edge
    input  logic rst,        // Asynchronous active-LOW reset
    output logic serial_out  // 1-bit serial output, MSB-first
);

    logic [7:0] tmp;   // Current 8-bit pattern being serialized
    logic [7:0] sh;    // PISO shift register
    logic [2:0] cnt;   // Bit counter within the 8-clock frame

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            sh         <= 8'b0000_0001;
            cnt        <= 3'd0;
            serial_out <= 1'b0;
        end else begin
            // Serialize MSB first
            serial_out <= sh[7];
            sh         <= {sh[6:0], 1'b0};
            cnt        <= cnt + 3'd1;

            // End of 8-bit frame: increment pattern and reload shift register
            if (cnt == 3'd7) begin
                tmp <= tmp + 8'd1;
                sh  <= tmp + 8'd1;
            end
        end
    end

endmodule
