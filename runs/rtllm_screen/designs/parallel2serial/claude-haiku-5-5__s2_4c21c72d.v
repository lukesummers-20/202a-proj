module parallel2serial (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [3:0] d,
    output reg        valid_out,
    output wire       dout
);

    reg [1:0] cnt;
    reg [3:0] data;

    // Serial output is the MSB of the data register
    assign dout = data[3];

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt       <= 2'd3;   // Load parallel data on first clock after reset
            data      <= 4'd0;
            valid_out <= 1'b0;
        end else if (cnt == 2'd3) begin
            data      <= d;
            cnt       <= 2'd0;
            valid_out <= 1'b1;
        end else begin
            cnt       <= cnt + 2'd1;
            data      <= {data[2:0], data[3]};
            valid_out <= 1'b0;
        end
    end

endmodule
