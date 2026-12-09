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
        IDLE  = 2'd0,
        ST1   = 2'd1,
        ST2   = 2'd2,
        FINISH = 2'd3
    } state_t;

    state_t state;

    logic [4:0] p0, p1, p2;
    logic [4:0] k00, k01, k02, k10, k11, k12, k20, k21, k22;

    logic [11:0] sum0, sum1, sum2;
    logic [4:0]  c0, c1, c2;
    logic [14:0] result;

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

        sum0 = 12'(k00) * 12'(p0) + 12'(k01) * 12'(p1) + 12'(k02) * 12'(p2);
        sum1 = 12'(k10) * 12'(p0) + 12'(k11) * 12'(p1) + 12'(k12) * 12'(p2);
        sum2 = 12'(k20) * 12'(p0) + 12'(k21) * 12'(p1) + 12'(k22) * 12'(p2);

        c0 = 5'(sum0 % 12'd26);
        c1 = 5'(sum1 % 12'd26);
        c2 = 5'(sum2 % 12'd26);

        result = {c0, c1, c2};
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        state <= ST1;
                    end
                end
                ST1: begin
                    done  <= 1'b0;
                    state <= ST2;
                end
                ST2: begin
                    ciphertext <= result;
                    done       <= 1'b1;
                    state      <= FINISH;
                end
                FINISH: begin
                    done  <= 1'b0;
                    state <= IDLE;
                end
                default: begin
                    state <= IDLE;
                    done  <= 1'b0;
                end
            endcase
        end
    end

endmodule
