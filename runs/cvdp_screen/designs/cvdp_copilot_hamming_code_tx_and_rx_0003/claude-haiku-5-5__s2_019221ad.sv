module hamming_code_receiver (
    input  logic [7:0] data_in,
    output logic [3:0] data_out
);

    logic c1, c2, c3;
    logic [2:0] syndrome;
    logic [7:0] corrected;

    always_comb begin
        // Even parity checks
        c3 = ^{data_in[7], data_in[5], data_in[3], data_in[1]};
        c2 = ^{data_in[7], data_in[6], data_in[3], data_in[2]};
        c1 = ^{data_in[7], data_in[6], data_in[5], data_in[4]};

        syndrome = {c1, c2, c3};

        // Error correction: flip the bit indicated by the syndrome (position 0 is not corrected)
        corrected = data_in;
        if (syndrome != 3'b000) begin
            corrected[syndrome] = ~corrected[syndrome];
        end

        // Output corrected data bits from positions 7, 6, 5, and 3
        data_out = {corrected[7], corrected[6], corrected[5], corrected[3]};
    end

endmodule
