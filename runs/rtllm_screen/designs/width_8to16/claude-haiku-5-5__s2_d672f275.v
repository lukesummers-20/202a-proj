module width_8to16 (
    input              clk,
    input              rst_n,
    input              valid_in,
    input      [7:0]   data_in,
    output reg         valid_out,
    output reg [15:0]  data_out
);

    reg [7:0] data_lock;  // holds the first 8-bit input (becomes upper byte)
    reg       flag;       // set when data_lock holds a pending first byte

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out  <= 16'd0;
            valid_out <= 1'b0;
            data_lock <= 8'd0;
            flag      <= 1'b0;
        end
        else begin
            if (valid_in) begin
                if (!flag) begin
                    // First valid byte: store it, wait for the second one
                    data_lock <= data_in;
                    flag      <= 1'b1;
                    valid_out <= 1'b0;
                end
                else begin
                    // Second valid byte: first byte in upper 8 bits, this one in lower 8 bits
                    data_out  <= {data_lock, data_in};
                    valid_out <= 1'b1;
                    flag      <= 1'b0;
                end
            end
            else begin
                valid_out <= 1'b0;
            end
        end
    end

endmodule
