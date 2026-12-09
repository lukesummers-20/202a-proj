module fibonacci_series (
    input  logic        clk,
    input  logic        rst,
    output logic [31:0] fib_out,
    output logic        overflow_flag
);

    logic [31:0] RegA;              // F(n-2)
    logic [31:0] RegB;              // F(n-1)
    logic        overflow_detected; // Overflow seen, restart on next cycle
    logic [32:0] next_fib;          // 33-bit sum to capture carry-out

    assign next_fib = {1'b0, RegA} + {1'b0, RegB};

    always_ff @(posedge clk) begin
        if (rst) begin
            RegA              <= 32'd0;
            RegB              <= 32'd1;
            fib_out           <= 32'd0;
            overflow_flag     <= 1'b0;
            overflow_detected <= 1'b0;
        end
        else if (overflow_detected) begin
            // Restart the sequence from F(0) and F(1)
            RegA              <= 32'd0;
            RegB              <= 32'd1;
            fib_out           <= 32'd0;
            overflow_flag     <= 1'b1;
            overflow_detected <= 1'b0;
        end
        else begin
            if (next_fib[32]) begin
                // Overflow: propagate final value, restart on next cycle
                overflow_detected <= 1'b1;
                fib_out           <= RegB;
            end
            else begin
                RegA    <= RegB;
                RegB    <= next_fib[31:0];
                fib_out <= RegB;
            end
        end
    end

endmodule
