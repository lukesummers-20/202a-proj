module piso_8bit (
    input  logic clk,      // Clock, data moves on positive edge
    input  logic rst,      // Asynchronous active-LOW reset
    output logic serial_out
);

    logic [7:0] tmp;       // Current 8-bit pattern being transmitted
    logic [7:0] shreg;     // Shift register used to serialize tmp MSB-first
    logic [2:0] cnt;       // Clock counter within each 8-bit frame

    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            tmp        <= 8'b0000_0001;
            shreg      <= 8'b0000_0001;
            cnt        <= 3'd0;
            serial_out <= 1'b0;
        end
        else begin
            serial_out <= shreg[7];
            shreg      <= {shreg[6:0], 1'b0};
            cnt        <= cnt + 3'd1;

            if (cnt == 3'd7) begin
                tmp   <= tmp + 8'd1;
                shreg <= tmp + 8'd1;
            end
        end
    end

endmodule
