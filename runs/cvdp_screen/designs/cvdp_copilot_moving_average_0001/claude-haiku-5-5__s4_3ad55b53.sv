module moving_average (
    input  wire        clk,
    input  wire        reset,
    input  wire [11:0] data_in,
    output reg  [11:0] data_out
);

    // 8-entry sample buffer (mem[0] = newest, mem[7] = oldest)
    reg [11:0] mem [0:7];

    // Running sum of the last 8 samples.
    // Max value = 8 * 4095 = 32760, which needs 15 bits.
    reg [14:0] sum;

    // Next-state sum: add the incoming sample, remove the oldest sample
    wire [14:0] sum_next = sum - {3'b000, mem[7]} + {3'b000, data_in};

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1) begin
                mem[i] <= 12'd0;
            end
            sum      <= 15'd0;
            data_out <= 12'd0;
        end else begin
            // Shift the new sample into the buffer
            mem[0] <= data_in;
            for (i = 1; i < 8; i = i + 1) begin
                mem[i] <= mem[i-1];
            end

            // Update running sum
            sum <= sum_next;

            // Integer average = sum / 8 (buffer is zero-filled after reset,
            // so fewer than 8 samples are divided by 8 as required)
            data_out <= sum_next[14:3];
        end
    end

endmodule
