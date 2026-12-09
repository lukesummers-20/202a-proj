module width_8to16 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    output reg         valid_out,
    output reg  [15:0] data_out
);

    reg [7:0] data_lock;  // Holds the first 8-bit data (goes to upper byte)
    reg       flag;       // 0: waiting for first data, 1: first data stored

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_lock <= 8'd0;
            flag      <= 1'b0;
            data_out  <= 16'd0;
            valid_out <= 1'b0;
        end
        else begin
            valid_out <= 1'b0;  // Default: no valid output this cycle

            if (valid_in) begin
                if (!flag) begin
                    // First data arrives: store it in the upper byte position
                    data_lock <= data_in;
                    flag      <= 1'b1;
                end
                else begin
                    // Second data arrives: concatenate and output
                    data_out  <= {data_lock, data_in};
                    valid_out <= 1'b1;
                    flag      <= 1'b0;
                end
            end
        end
    end

endmodule
