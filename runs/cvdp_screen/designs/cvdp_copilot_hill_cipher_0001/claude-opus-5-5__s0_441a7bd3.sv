module hill_cipher (
    input  logic        clk,
    input  logic        reset,
    input  logic        start,
    input  logic [14:0] plaintext,
    input  logic [44:0] key,
    output logic [14:0] ciphertext,
    output logic        done
);

    typedef enum logic [1:0] {
        IDLE        = 2'd0,
        COMPUTE     = 2'd1,
        COMPUTE_MOD = 2'd2,
        DONE        = 2'd3
    } state_t;

    state_t state;

    logic [4:0]  P0, P1, P2;
    logic [4:0]  K00, K01, K02, K10, K11, K12, K20, K21, K22;
    logic [11:0] S0, S1, S2;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            done       <= 1'b0;
            P0 <= '0; P1 <= '0; P2 <= '0;
            K00 <= '0; K01 <= '0; K02 <= '0;
            K10 <= '0; K11 <= '0; K12 <= '0;
            K20 <= '0; K21 <= '0; K22 <= '0;
            S0 <= '0; S1 <= '0; S2 <= '0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        P0  <= plaintext[14:10];
                        P1  <= plaintext[9:5];
                        P2  <= plaintext[4:0];
                        K00 <= key[44:40];
                        K01 <= key[39:35];
                        K02 <= key[34:30];
                        K10 <= key[29:25];
                        K11 <= key[24:20];
                        K12 <= key[19:15];
                        K20 <= key[14:10];
                        K21 <= key[9:5];
                        K22 <= key[4:0];
                        state <= COMPUTE;
                    end
                end
                COMPUTE: begin
                    done <= 1'b0;
                    S0 <= 12'(K00 * P0) + 12'(K01 * P1) + 12'(K02 * P2);
                    S1 <= 12'(K10 * P0) + 12'(K11 * P1) + 12'(K12 * P2);
                    S2 <= 12'(K20 * P0) + 12'(K21 * P1) + 12'(K22 * P2);
                    state <= COMPUTE_MOD;
                end
                COMPUTE_MOD: begin
                    ciphertext <= {5'(S0 % 12'd26), 5'(S1 % 12'd26), 5'(S2 % 12'd26)};
                    done       <= 1'b1;
                    state      <= DONE;
                end
                DONE: begin
                    done  <= 1'b0;
                    state <= IDLE;
                end
                default: begin
                    done  <= 1'b0;
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
