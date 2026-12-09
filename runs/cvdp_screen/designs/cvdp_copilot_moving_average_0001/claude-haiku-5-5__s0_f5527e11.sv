module moving_average (
    input              clk,
    input              reset,
    input      [11:0]  data_in,
    output reg [11:0]  data_out
);

    // Circular buffer holding the last 8 samples
    reg [11:0] mem [0:7];
    reg [2:0]  wr_ptr;

    // Running sum of the 8 buffered samples.
    // Max value = 8 * 4095 = 32760, which fits in 15 bits.
    reg [14:0] sum;

    reg [14:0] next_sum;
    reg [11:0] oldest;
    integer    i;

    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1)
                mem[i] <= 12'd0;
            wr_ptr   <= 3'd0;
            sum      <= 15'd0;
            data_out <= 12'd0;
        end else begin
            oldest   = mem[wr_ptr];
            next_sum = sum - {3'b000, oldest} + {3'b000, data_in};

            mem[wr_ptr] <= data_in;
            wr_ptr      <= wr_ptr + 3'd1;
            sum         <= next_sum;

            // Integer average = sum / 8. Buffer is cleared on reset, so
            // during warm-up the missing samples count as zero, giving
            // (sum of available samples) / 8 as required.
            data_out    <= next_sum[14:3];
        end
    end

endmodule
