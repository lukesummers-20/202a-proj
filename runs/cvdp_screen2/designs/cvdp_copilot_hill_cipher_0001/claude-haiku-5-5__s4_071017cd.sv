module hill_cipher (
    input  logic        clk,         // clock
    input  logic        reset,       // active-high asynchronous reset
    input  logic        start,       // request: encrypt the block on plaintext with key
    input  logic [14:0] plaintext,   // three 5-bit letters {P0, P1, P2}
    input  logic [44:0] key,         // nine 5-bit elements {K00, K01, K02, K10, K11, K12, K20, K21, K22}
    output logic [14:0] ciphertext,  // three 5-bit letters {C0, C1, C2} (registered)
    output logic        done         // one-cycle pulse when ciphertext is updated (registered)
);

    typedef enum logic [1:0] {IDLE, S1, S2, DONE} state_t;

    state_t state;

    logic [4:0]  p0, p1, p2;
    logic [4:0]  k00, k01, k02, k10, k11, k12, k20, k21, k22;
    logic [11:0] s0, s1, s2;
    logic [4:0]  c0, c1, c2;

    always_comb begin
        p0  = plaintext[14:10];
        p1  = plaintext[9:5];
        p2  = plaintext[4:0];

        k00 = key[44:40];
        k01 = key[39:35];
        k02 = key[34:30];
        k10 = key[29:25];
        k11 = key[24:20];
        k12 = key[19:15];
        k20 = key[14:10];
        k21 = key[9:5];
        k22 = key[4:0];

        s0 = k00 * p0 + k01 * p1 + k02 * p2;
        s1 = k10 * p0 + k11 * p1 + k12 * p2;
        s2 = k20 * p0 + k21 * p1 + k22 * p2;

        c0 = 5'(s0 % 12'd26);
        c1 = 5'(s1 % 12'd26);
        c2 = 5'(s2 % 12'd26);
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        state <= S1;
                    end
                end
                S1: begin
                    state <= S2;
                end
                S2: begin
                    state      <= DONE;
                    ciphertext <= {c0, c1, c2};
                    done       <= 1'b1;
                end
                DONE: begin
                    state <= IDLE;
                    done  <= 1'b0;
                end
                default: begin
                    state <= IDLE;
                    done  <= 1'b0;
                end
            endcase
        end
    end

endmodule
