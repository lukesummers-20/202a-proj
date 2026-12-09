module serial2parallel (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       din_serial,
    input  wire       din_valid,
    output reg  [7:0] dout_parallel,
    output reg        dout_valid
);

    reg [3:0] cnt;        // counts valid serial bits received (0..7)
    reg [7:0] shreg;      // shift register collecting serial bits
    reg       pending;    // indicates the next cycle is the output cycle

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt           <= 4'd0;
            shreg         <= 8'd0;
            pending       <= 1'b0;
            dout_parallel <= 8'd0;
            dout_valid    <= 1'b0;
        end else begin
            if (pending) begin
                // Output cycle: present the completed byte, ignore din_serial
                dout_parallel <= shreg;
                dout_valid    <= 1'b1;
                pending       <= 1'b0;
            end else begin
                dout_valid <= 1'b0;
                if (din_valid) begin
                    // MSB first: shift left, new bit enters LSB position
                    shreg <= {shreg[6:0], din_serial};
                    if (cnt == 4'd7) begin
                        cnt     <= 4'd0;
                        pending <= 1'b1;
                    end else begin
                        cnt <= cnt + 4'd1;
                    end
                end
            end
        end
    end

endmodule
