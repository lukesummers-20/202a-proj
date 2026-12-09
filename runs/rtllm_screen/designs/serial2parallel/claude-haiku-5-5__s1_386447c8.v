module serial2parallel (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       din_serial,
    input  wire       din_valid,
    output reg  [7:0] dout_parallel,
    output reg        dout_valid
);

    reg [7:0] shift_reg;
    reg [3:0] cnt;
    reg       pending;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            shift_reg     <= 8'd0;
            cnt           <= 4'd0;
            pending       <= 1'b0;
            dout_parallel <= 8'd0;
            dout_valid    <= 1'b0;
        end else begin
            dout_valid <= 1'b0;

            if (pending) begin
                // Output cycle: present the completed byte, ignore din_serial
                dout_parallel <= shift_reg;
                dout_valid    <= 1'b1;
                pending       <= 1'b0;
            end else if (din_valid) begin
                // Shift in MSB first
                shift_reg <= {shift_reg[6:0], din_serial};
                if (cnt == 4'd7) begin
                    cnt     <= 4'd0;
                    pending <= 1'b1;
                end else begin
                    cnt <= cnt + 4'd1;
                end
            end
        end
    end

endmodule
