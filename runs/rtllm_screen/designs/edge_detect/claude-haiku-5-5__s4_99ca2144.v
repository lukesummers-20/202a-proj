module edge_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire a,
    output reg  rise,
    output reg  down
);

    reg a_prev;

    always @(posedge clk) begin
        if (!rst_n) begin
            a_prev <= 1'b0;
            rise   <= 1'b0;
            down   <= 1'b0;
        end else begin
            a_prev <= a;
            rise   <= a & ~a_prev;   // 0 -> 1 transition detected
            down   <= ~a & a_prev;   // 1 -> 0 transition detected
        end
    end

endmodule
