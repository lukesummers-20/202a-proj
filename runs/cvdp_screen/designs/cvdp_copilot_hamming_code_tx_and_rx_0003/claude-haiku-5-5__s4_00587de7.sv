module hamming_code_receiver (
    input  logic [7:0] data_in,   // [7:1] = Hamming codeword, [0] = redundant bit
    output logic [3:0] data_out   // Corrected data bits: {bit4@7, bit3@6, bit2@5, bit1@3}
);

    logic       c1, c2, c3;
    logic [2:0] syndrome;
    logic [7:0] corrected;

    always_comb begin
        // Even parity checks
        c3 = ^{data_in[7], data_in[5], data_in[3], data_in[1]};
        c2 = ^{data_in[7], data_in[6], data_in[3], data_in[2]};
        c1 = ^{data_in[7], data_in[6], data_in[5], data_in[4]};

        // Syndrome gives the error position directly
        syndrome = {c1, c2, c3};

        // Correct the indicated bit (position 0 is the redundant bit and is never corrected)
        corrected = data_in;
        if (syndrome != 3'b000)
            corrected[syndrome] = ~corrected[syndrome];

        // Extract corrected data bits from positions 7, 6, 5, 3
        data_out = {corrected[7], corrected[6], corrected[5], corrected[3]};
    end

endmodule
