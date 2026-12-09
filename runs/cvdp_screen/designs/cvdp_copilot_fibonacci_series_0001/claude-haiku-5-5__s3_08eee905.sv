module fibonacci_series (
    input  logic        clk,
    input  logic        rst,
    output logic [31:0] fib_out,
    output logic        overflow_flag
);

    logic [31:0] RegA;
    logic [31:0] RegB;
    logic        overflow_detected;
    logic [32:0] next_fib;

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
            // Restart sequence after overflow
            RegA              <= 32'd0;
            RegB              <= 32'd1;
            fib_out           <= 32'd0;
            overflow_flag     <= 1'b1;
            overflow_detected <= 1'b0;
        end
        else if (next_fib[32]) begin
            // Overflow detected: propagate last valid Fibonacci number
            overflow_detected <= 1'b1;
            fib_out           <= RegB;
            RegA              <= RegA;
            RegB              <= RegB;
        end
        else begin
            RegA              <= RegB;
            RegB              <= next_fib[31:0];
            fib_out           <= next_fib[31:0];
            overflow_detected <= 1'b0;
        end
    end

endmodule
