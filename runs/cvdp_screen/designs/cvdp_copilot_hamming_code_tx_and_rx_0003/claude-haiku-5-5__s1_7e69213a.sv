module hamming_code_receiver (
    input  logic [7:0] data_in,
    output logic [3:0] data_out
);

    logic       c1, c2, c3;
    logic [2:0] syndrome;
    logic [7:0] corrected;

    always_comb begin
        // Even parity checks
        c3 = ^{data_in[1], data_in[3], data_in[5], data_in[7]};
        c2 = ^{data_in[2], data_in[3], data_in[6], data_in[7]};
        c1 = ^{data_in[4], data_in[5], data_in[6], data_in[7]};

        syndrome = {c1, c2, c3};

        // Default: pass input through unchanged
        corrected = data_in;

        // Correct the single-bit error at the position indicated by the syndrome.
        // Syndrome 0 points to the redundant bit data_in[0], which is never corrected.
        if (syndrome != 3'b000) begin
            corrected[syndrome] = ~data_in[syndrome];
        end

        // Extract data bits in sequential order:
        // data bit 1 -> pos 3, data bit 2 -> pos 5, data bit 3 -> pos 6, data bit 4 -> pos 7
        data_out = {corrected[7], corrected[6], corrected[5], corrected[3]};
    end

endmodule
