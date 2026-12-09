module hill_cipher (
    input  logic        clk,         // clock
    input  logic        reset,       // active-high asynchronous reset
    input  logic        start,       // request: encrypt the block on plaintext with key
    input  logic [14:0] plaintext,   // three 5-bit letters {P0, P1, P2}
    input  logic [44:0] key,         // nine 5-bit elements {K00, K01, K02, K10, K11, K12, K20, K21, K22}
    output logic [14:0] ciphertext,  // three 5-bit letters {C0, C1, C2} (registered)
    output logic        done         // one-cycle pulse when ciphertext is updated (registered)
);

    typedef enum logic [1:0] {
        IDLE = 2'd0,
        S1   = 2'd1,
        S2   = 2'd2,
        S3   = 2'd3
    } state_t;

    state_t      state;
    logic [14:0] p_reg;
    logic [44:0] k_reg;

    logic [4:0]  p0, p1, p2;
    logic [4:0]  k00, k01, k02, k10, k11, k12, k20, k21, k22;
    logic [11:0] sum0, sum1, sum2;
    logic [4:0]  c0, c1, c2;

    always_comb begin
        p0  = p_reg[14:10];
        p1  = p_reg[9:5];
        p2  = p_reg[4:0];

        k00 = k_reg[44:40];
        k01 = k_reg[39:35];
        k02 = k_reg[34:30];
        k10 = k_reg[29:25];
        k11 = k_reg[24:20];
        k12 = k_reg[19:15];
        k20 = k_reg[14:10];
        k21 = k_reg[9:5];
        k22 = k_reg[4:0];

        sum0 = 12'(k00 * p0) + 12'(k01 * p1) + 12'(k02 * p2);
        sum1 = 12'(k10 * p0) + 12'(k11 * p1) + 12'(k12 * p2);
        sum2 = 12'(k20 * p0) + 12'(k21 * p1) + 12'(k22 * p2);

        c0 = 5'(sum0 % 12'd26);
        c1 = 5'(sum1 % 12'd26);
        c2 = 5'(sum2 % 12'd26);
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            p_reg      <= '0;
            k_reg      <= '0;
            ciphertext <= '0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        p_reg <= plaintext;
                        k_reg <= key;
                        state <= S1;
                    end
                end
                S1: begin
                    state <= S2;
                end
                S2: begin
                    ciphertext <= {c0, c1, c2};
                    done       <= 1'b1;
                    state      <= S3;
                end
                S3: begin
                    done  <= 1'b0;
                    state <= IDLE;
                end
                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
