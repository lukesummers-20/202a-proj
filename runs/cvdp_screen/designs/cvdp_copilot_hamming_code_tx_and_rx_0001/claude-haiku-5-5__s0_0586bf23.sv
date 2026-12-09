module hamming_code_tx_for_4bit (
    input  logic [3:0] data_in,
    output logic [7:0] data_out
);

    // Parity bits (even parity over the specified data bits)
    logic p1, p2, p4;

    assign p1 = data_in[0] ^ data_in[1] ^ data_in[3];
    assign p2 = data_in[0] ^ data_in[2] ^ data_in[3];
    assign p4 = data_in[1] ^ data_in[2] ^ data_in[3];

    // Output assembly
    assign data_out[0] = 1'b0;     // Redundant bit fixed to 0
    assign data_out[1] = p1;       // Parity bit P1
    assign data_out[2] = p2;       // Parity bit P2
    assign data_out[3] = data_in[0];
    assign data_out[4] = p4;       // Parity bit P4
    assign data_out[5] = data_in[1];
    assign data_out[6] = data_in[2];
    assign data_out[7] = data_in[3];

endmodule
