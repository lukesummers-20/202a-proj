module hill_cipher (
    input  logic        clk,         // clock
    input  logic        reset,       // active-high asynchronous reset
    input  logic        start,       // request: encrypt the block on plaintext with key
    input  logic [14:0] plaintext,   // three 5-bit letters {P0, P1, P2}
    input  logic [44:0] key,         // nine 5-bit elements {K00, K01, K02, K10, K11, K12, K20, K21, K22}
    output logic [14:0] ciphertext,  // three 5-bit letters {C0, C1, C2} (registered)
    output logic        done         // one-cycle pulse when ciphertext is updated (registered)
);
