module hamming_code_receiver (
    input  logic [7:0] data_in,
    output logic [3:0] data_out
);

    logic       c1, c2, c3;
    logic [2:0] syndrome;
    logic [7:0] corrected;

    // Even parity checks
    assign c3 = data_in[1] ^ data_in[3] ^ data_in[5] ^ data_in[7];
    assign c2 = data_in[2] ^ data_in[3] ^ data_in[6] ^ data_in[7];
    assign c1 = data_in[4] ^ data_in[5] ^ data_in[6] ^ data_in[7];

    assign syndrome = {c1, c2, c3};

    // Error correction: flip the bit indicated by the syndrome.
    // Syndrome 0 means no error (data_in[0] is the redundant bit and is not corrected).
    always_comb begin
        corrected = data_in;
        if (syndrome != 3'b000) begin
            corrected[syndrome] = ~data_in[syndrome];
        end
    end

    // Output the corrected data bits at positions 7, 6, 5, and 3
    assign data_out = {corrected[7], corrected[6], corrected[5], corrected[3]};

endmodule
