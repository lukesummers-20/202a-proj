module moving_average (
    input  wire        clk,
    input  wire        reset,
    input  wire [11:0] data_in,
    output reg  [11:0] data_out
);

    // Circular buffer holding the last 8 samples
    reg [11:0] mem [0:7];

    // Write/read pointer into the circular buffer
    reg [2:0]  ptr;

    // Running sum of the 8 buffered samples.
    // Max value = 8 * 4095 = 32760, which fits in 15 bits.
    reg [14:0] sum;

    // Combinational next-sum: remove oldest sample, add new sample
    wire [11:0] oldest   = mem[ptr];
    wire [14:0] sum_next = sum - {3'b000, oldest} + {3'b000, data_in};

    integer i;

    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1) begin
                mem[i] <= 12'd0;
            end
            ptr      <= 3'd0;
            sum      <= 15'd0;
            data_out <= 12'd0;
        end else begin
            mem[ptr] <= data_in;
            ptr      <= ptr + 3'd1;
            sum      <= sum_next;
            // Divide by 8 (integer average over the window, zeros count
            // as missing samples before the buffer is filled)
            data_out <= sum_next[14:3];
        end
    end

endmodule
