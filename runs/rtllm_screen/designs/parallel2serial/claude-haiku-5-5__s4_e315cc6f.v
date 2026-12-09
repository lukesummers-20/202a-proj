module parallel2serial (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [3:0] d,
    output wire       valid_out,
    output wire       dout
);

    reg [3:0] data;
    reg [1:0] cnt;
    reg       valid;

    always @(posedge clk) begin
        if (!rst_n) begin
            data  <= 4'b0;
            cnt   <= 2'd0;
            valid <= 1'b0;
        end else if (cnt == 2'd3) begin
            data  <= d;
            cnt   <= 2'd0;
            valid <= 1'b1;
        end else begin
            data  <= {data[2:0], 1'b0};
            cnt   <= cnt + 2'd1;
            valid <= 1'b0;
        end
    end

    assign valid_out = valid;
    assign dout      = data[3];

endmodule
