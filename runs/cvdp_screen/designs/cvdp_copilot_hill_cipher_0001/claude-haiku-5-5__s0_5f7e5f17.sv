module hill_cipher (
    input  logic        clk,
    input  logic        reset,       // asynchronous, active HIGH
    input  logic        start,
    input  logic [14:0] plaintext,   // 3 letters, 5 bits each
    input  logic [44:0] key,         // 3x3 key matrix, 5 bits each, row-major
    output logic [14:0] ciphertext,
    output logic        done
);

    typedef enum logic [1:0] {
        IDLE = 2'd0,
        LOAD = 2'd1,
        MUL  = 2'd2,
        DONE = 2'd3
    } state_t;

    state_t state;

    logic [4:0]  p_reg   [3];      // latched plaintext vector
    logic [4:0]  k_reg   [3][3];   // latched key matrix
    logic [10:0] sum_reg [3];      // raw (unreduced) row sums

    assign done = (state == DONE);

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            for (int i = 0; i < 3; i++) begin
                p_reg[i]   <= 5'd0;
                sum_reg[i] <= 11'd0;
                for (int j = 0; j < 3; j++) begin
                    k_reg[i][j] <= 5'd0;
                end
            end
        end
        else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        p_reg[0] <= plaintext[14:10];
                        p_reg[1] <= plaintext[9:5];
                        p_reg[2] <= plaintext[4:0];
                        for (int i = 0; i < 3; i++) begin
                            for (int j = 0; j < 3; j++) begin
                                k_reg[i][j] <= key[44 - 5*(3*i + j) -: 5];
                            end
                        end
                        state <= LOAD;
                    end
                end

                LOAD: begin
                    // Compute raw row sums of K * P
                    for (int i = 0; i < 3; i++) begin
                        sum_reg[i] <= (11'(k_reg[i][0]) * 11'(p_reg[0])) +
                                      (11'(k_reg[i][1]) * 11'(p_reg[1])) +
                                      (11'(k_reg[i][2]) * 11'(p_reg[2]));
                    end
                    state <= MUL;
                end

                MUL: begin
                    // Apply modulo 26 and produce ciphertext
                    ciphertext[14:10] <= 5'(sum_reg[0] % 11'd26);
                    ciphertext[9:5]   <= 5'(sum_reg[1] % 11'd26);
                    ciphertext[4:0]   <= 5'(sum_reg[2] % 11'd26);
                    state <= DONE;
                end

                DONE: begin
                    if (start) begin
                        p_reg[0] <= plaintext[14:10];
                        p_reg[1] <= plaintext[9:5];
                        p_reg[2] <= plaintext[4:0];
                        for (int i = 0; i < 3; i++) begin
                            for (int j = 0; j < 3; j++) begin
                                k_reg[i][j] <= key[44 - 5*(3*i + j) -: 5];
                            end
                        end
                        state <= LOAD;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
