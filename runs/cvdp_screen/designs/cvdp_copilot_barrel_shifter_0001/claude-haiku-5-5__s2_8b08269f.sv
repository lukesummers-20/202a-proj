module barrel_shifter_8bit (
    input  logic [7:0] data_in,
    input  logic [2:0] shift_bits,
    input  logic       left_right,
    output logic [7:0] data_out
);

    // Logarithmic (staged) barrel shifter implementation
    // Left shift stages: shift by 1, 2, 4 as selected by shift_bits[0], [1], [2]
    logic [7:0] left_s1, left_s2, left_s3;
    // Right shift stages
    logic [7:0] right_s1, right_s2, right_s3;

    always_comb begin
        // Left shift path (zeros inserted at LSBs)
        left_s1 = shift_bits[0] ? {data_in[6:0], 1'b0}  : data_in;
        left_s2 = shift_bits[1] ? {left_s1[5:0], 2'b00} : left_s1;
        left_s3 = shift_bits[2] ? {left_s2[3:0], 4'b0000} : left_s2;

        // Right shift path (zeros inserted at MSBs)
        right_s1 = shift_bits[0] ? {1'b0, data_in[7:1]}  : data_in;
        right_s2 = shift_bits[1] ? {2'b00, right_s1[7:2]} : right_s1;
        right_s3 = shift_bits[2] ? {4'b0000, right_s2[7:4]} : right_s2;

        // Direction select
        data_out = left_right ? left_s3 : right_s3;
    end

endmodule
