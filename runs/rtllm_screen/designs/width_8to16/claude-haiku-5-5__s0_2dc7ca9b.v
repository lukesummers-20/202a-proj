module width_8to16 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    output reg         valid_out,
    output reg [15:0]  data_out
);

    // Holds the first 8-bit word until the second one arrives
    reg [7:0] data_lock;
    // Flag: 1 when data_lock holds a valid first byte
    reg       flag;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out   <= 16'd0;
            valid_out  <= 1'b0;
            data_lock  <= 8'd0;
            flag       <= 1'b0;
        end
        else begin
            valid_out <= 1'b0;

            if (valid_in) begin
                if (!flag) begin
                    // First arriving byte goes to the higher 8 bits later
                    data_lock <= data_in;
                    flag      <= 1'b1;
                end
                else begin
                    // Second byte arrives: concatenate, first byte in high part
                    data_out  <= {data_lock, data_in};
                    valid_out <= 1'b1;
                    flag      <= 1'b0;
                end
            end
        end
    end

endmodule
