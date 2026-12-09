module moving_average (
    input             clk,
    input             reset,
    input      [11:0] data_in,
    output reg [11:0] data_out
);

    // 8-sample memory buffer (shift register), cleared on reset
    reg [11:0] mem [0:7];

    // Running sum of the last 8 samples.
    // Max value = 8 * 4095 = 32760, which requires 15 bits.
    reg [14:0] sum;

    // Sample leaving the window
    wire [11:0] oldest = mem[7];

    // Updated sum: add newest sample, remove oldest sample
    wire [14:0] sum_next = sum - {3'b000, oldest} + {3'b000, data_in};

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1) begin
                mem[i] <= 12'd0;
            end
            sum      <= 15'd0;
            data_out <= 12'd0;
        end else begin
            mem[0] <= data_in;
            for (i = 1; i < 8; i = i + 1) begin
                mem[i] <= mem[i-1];
            end
            sum      <= sum_next;
            // Integer average: sum divided by 8 (samples not yet received count as zero)
            data_out <= sum_next[14:3];
        end
    end

endmodule
