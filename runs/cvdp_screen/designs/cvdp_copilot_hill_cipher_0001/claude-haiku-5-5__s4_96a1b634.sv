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
        IDLE = 2'd0,
        S1   = 2'd1,
        S2   = 2'd2,
        DONE = 2'd3
    } state_t;

    state_t state;

    logic [4:0]  p_reg [0:2];
    logic [4:0]  k_reg [0:2][0:2];
    logic [10:0] sum_reg [0:2];

    integer i, j;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= '0;
            done       <= 1'b0;
            for (i = 0; i < 3; i++) begin
                p_reg[i]   <= '0;
                sum_reg[i] <= '0;
                for (j = 0; j < 3; j++) begin
                    k_reg[i][j] <= '0;
                end
            end
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        p_reg[0]    <= plaintext[14:10];
                        p_reg[1]    <= plaintext[9:5];
                        p_reg[2]    <= plaintext[4:0];
                        k_reg[0][0] <= key[44:40];
                        k_reg[0][1] <= key[39:35];
                        k_reg[0][2] <= key[34:30];
                        k_reg[1][0] <= key[29:25];
                        k_reg[1][1] <= key[24:20];
                        k_reg[1][2] <= key[19:15];
                        k_reg[2][0] <= key[14:10];
                        k_reg[2][1] <= key[9:5];
                        k_reg[2][2] <= key[4:0];
                        done        <= 1'b0;
                        state       <= S1;
                    end
                end

                S1: begin
                    for (i = 0; i < 3; i++) begin
                        sum_reg[i] <= 11'(k_reg[i][0]) * 11'(p_reg[0])
                                    + 11'(k_reg[i][1]) * 11'(p_reg[1])
                                    + 11'(k_reg[i][2]) * 11'(p_reg[2]);
                    end
                    state <= S2;
                end

                S2: begin
                    ciphertext[14:10] <= 5'(sum_reg[0] % 11'd26);
                    ciphertext[9:5]   <= 5'(sum_reg[1] % 11'd26);
                    ciphertext[4:0]   <= 5'(sum_reg[2] % 11'd26);
                    done              <= 1'b1;
                    state             <= DONE;
                end

                DONE: begin
                    if (start) begin
                        p_reg[0]    <= plaintext[14:10];
                        p_reg[1]    <= plaintext[9:5];
                        p_reg[2]    <= plaintext[4:0];
                        k_reg[0][0] <= key[44:40];
                        k_reg[0][1] <= key[39:35];
                        k_reg[0][2] <= key[34:30];
                        k_reg[1][0] <= key[29:25];
                        k_reg[1][1] <= key[24:20];
                        k_reg[1][2] <= key[19:15];
                        k_reg[2][0] <= key[14:10];
                        k_reg[2][1] <= key[9:5];
                        k_reg[2][2] <= key[4:0];
                        done        <= 1'b0;
                        state       <= S1;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
