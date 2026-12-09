module hamming_code_tx_for_4bit (
    input  logic [3:0] data_in,
    output logic [7:0] data_out
);

    logic p1, p2, p4;

    // Even parity bits
    assign p1 = data_in[0] ^ data_in[1] ^ data_in[3];  // covers d0, d1, d3
    assign p2 = data_in[0] ^ data_in[2] ^ data_in[3];  // covers d0, d2, d3
    assign p4 = data_in[1] ^ data_in[2] ^ data_in[3];  // covers d1, d2, d3

    always_comb begin
        data_out[0] = 1'b0;      // redundant bit fixed to 0
        data_out[1] = p1;
        data_out[2] = p2;
        data_out[3] = data_in[0];
        data_out[4] = p4;
        data_out[5] = data_in[1];
        data_out[6] = data_in[2];
        data_out[7] = data_in[3];
    end

endmodule
