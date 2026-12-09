module width_8to16 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    output reg         valid_out,
    output reg [15:0]  data_out
);

    // Holds the first 8-bit input (placed in the higher byte of the output)
    reg [7:0] data_lock;
    // Flag indicating that data_lock holds a pending first byte
    reg       flag;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_lock <= 8'd0;
            flag      <= 1'b0;
            valid_out <= 1'b0;
            data_out  <= 16'd0;
        end
        else begin
            valid_out <= 1'b0;             // default: no new output this cycle

            if (valid_in) begin
                if (!flag) begin
                    // First byte: store it in the high byte position and wait
                    data_lock <= data_in;
                    flag      <= 1'b1;
                end
                else begin
                    // Second byte: concatenate and produce output
                    data_out  <= {data_lock, data_in};
                    valid_out <= 1'b1;
                    flag      <= 1'b0;
                end
            end
        end
    end

endmodule
