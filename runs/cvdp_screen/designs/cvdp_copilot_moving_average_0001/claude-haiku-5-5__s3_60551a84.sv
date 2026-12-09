module moving_average (
    input  wire        clk,
    input  wire        reset,
    input  wire [11:0] data_in,
    output reg  [11:0] data_out
);

    // 8-entry sample buffer
    reg [11:0] mem [0:7];
    reg [2:0]  ptr;      // index of oldest sample / next write location
    reg [14:0] sum;      // running sum of the 8 samples (8 * 4095 fits in 15 bits)
    reg [14:0] sum_n;    // next-state sum
    integer    i;

    always @(*) begin
        sum_n = sum - {3'b000, mem[ptr]} + {3'b000, data_in};
    end

    always @(posedge clk) begin
        if (reset) begin
            for (i = 0; i < 8; i = i + 1) begin
                mem[i] <= 12'd0;
            end
            ptr      <= 3'd0;
            sum      <= 15'd0;
            data_out <= 12'd0;
        end else begin
            mem[ptr]  <= data_in;
            ptr       <= ptr + 3'd1;
            sum       <= sum_n;
            data_out  <= sum_n[14:3];   // integer division by 8
        end
    end

endmodule
