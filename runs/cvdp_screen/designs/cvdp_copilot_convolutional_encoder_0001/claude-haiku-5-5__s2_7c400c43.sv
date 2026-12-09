module convolutional_encoder (
    input  wire clk,
    input  wire rst,
    input  wire data_in,
    output reg  encoded_bit1,
    output reg  encoded_bit2
);

    // 2-bit shift register holding the previous two input bits
    // sr[0] = u[n-1], sr[1] = u[n-2]
    reg [1:0] sr;

    // g1 = 111 -> x^2 + x + 1 : u[n] ^ u[n-1] ^ u[n-2]
    // g2 = 101 -> x^2 + 1     : u[n] ^ u[n-2]
    wire g1_out = data_in ^ sr[0] ^ sr[1];
    wire g2_out = data_in ^ sr[1];

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            sr           <= 2'b00;
            encoded_bit1 <= 1'b0;
            encoded_bit2 <= 1'b0;
        end else begin
            sr           <= {sr[0], data_in};
            encoded_bit1 <= g1_out;
            encoded_bit2 <= g2_out;
        end
    end

endmodule
