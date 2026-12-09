module convolutional_encoder (
    input  wire clk,
    input  wire rst,         // asynchronous, active high
    input  wire data_in,
    output reg  encoded_bit1,
    output reg  encoded_bit2
);

    // Shift register holding the previous two input bits
    // sr[0] = u(t-1), sr[1] = u(t-2)
    reg [1:0] sr;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            sr            <= 2'b00;
            encoded_bit1  <= 1'b0;
            encoded_bit2  <= 1'b0;
        end else begin
            // g1 = 111 : u(t) ^ u(t-1) ^ u(t-2)
            encoded_bit1  <= data_in ^ sr[0] ^ sr[1];
            // g2 = 101 : u(t) ^ u(t-2)
            encoded_bit2  <= data_in ^ sr[1];
            // Shift in the current bit
            sr            <= {sr[0], data_in};
        end
    end

endmodule
