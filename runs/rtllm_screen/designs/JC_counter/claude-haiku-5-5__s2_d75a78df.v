module JC_counter (
    input  wire        clk,
    input  wire        rst_n,
    output reg  [63:0] Q
);

    // 64-bit Johnson (torsional ring) counter
    // Increment phase (Q[0] == 0): shift right, insert 1 at MSB
    // Decrement phase (Q[0] == 1): shift right, insert 0 at MSB
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            Q <= 64'd0;
        end else if (Q[0] == 1'b0) begin
            Q <= {1'b1, Q[63:1]};
        end else begin
            Q <= {1'b0, Q[63:1]};
        end
    end

endmodule
