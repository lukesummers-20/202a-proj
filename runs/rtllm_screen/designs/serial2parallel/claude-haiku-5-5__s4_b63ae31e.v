module serial2parallel (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       din_serial,
    input  wire       din_valid,
    output reg  [7:0] dout_parallel,
    output reg        dout_valid
);

    // cnt: number of valid serial bits received in the current group (0..8),
    // plus a state (9) for the output-ignore cycle.
    reg [3:0] cnt;
    reg [7:0] sr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt            <= 4'd0;
            sr             <= 8'd0;
            dout_parallel  <= 8'd0;
            dout_valid     <= 1'b0;
        end else begin
            dout_valid <= 1'b0;

            if (cnt == 4'd8) begin
                // All 8 bits received: present parallel data on this cycle
                dout_parallel <= sr;
                dout_valid    <= 1'b1;
                cnt           <= 4'd9;
            end else if (cnt == 4'd9) begin
                // Output cycle: din_serial is ignored, next group starts afterwards
                cnt <= 4'd0;
            end else if (din_valid) begin
                // Shift in MSB first
                sr  <= {sr[6:0], din_serial};
                cnt <= cnt + 4'd1;
            end
        end
    end

endmodule
