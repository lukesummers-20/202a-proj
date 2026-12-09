module serial2parallel (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       din_serial,
    input  wire       din_valid,
    output reg  [7:0] dout_parallel,
    output reg        dout_valid
);

    reg [3:0] cnt;      // counts valid serial bits received (0..7)
    reg [7:0] shift;    // shift register collecting serial bits
    reg       full;     // set when 8th bit has been received; output on next cycle

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt           <= 4'd0;
            shift         <= 8'd0;
            full          <= 1'b0;
            dout_parallel <= 8'd0;
            dout_valid    <= 1'b0;
        end else if (full) begin
            // Output cycle: present the 8-bit word, ignore din_serial
            dout_parallel <= shift;
            dout_valid    <= 1'b1;
            full          <= 1'b0;
            cnt           <= 4'd0;
        end else begin
            dout_valid <= 1'b0;
            if (din_valid) begin
                shift <= {shift[6:0], din_serial};   // MSB first
                if (cnt == 4'd7) begin
                    cnt  <= 4'd0;
                    full <= 1'b1;
                end else begin
                    cnt  <= cnt + 4'd1;
                end
            end
        end
    end

endmodule
