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
        IDLE   = 2'd0,
        CALC   = 2'd1,
        REDUCE = 2'd2,
        DONE   = 2'd3
    } state_t;

    state_t state;

    // Latched inputs
    logic [4:0] preg [0:2];
    logic [4:0] kreg [0:8];

    // Intermediate row sums (max 3 * 25 * 25 = 1875, fits in 11 bits)
    logic [10:0] sum [0:2];

    integer i;
    integer j;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            for (i = 0; i < 3; i = i + 1) begin
                preg[i] <= 5'd0;
                sum[i]  <= 11'd0;
            end
            for (i = 0; i < 9; i = i + 1) begin
                kreg[i] <= 5'd0;
            end
        end
        else begin
            case (state)
                IDLE, DONE: begin
                    if (start) begin
                        // Latch plaintext letters: P0 = first letter, P1 = second, P2 = third
                        preg[0] <= plaintext[14:10];
                        preg[1] <= plaintext[9:5];
                        preg[2] <= plaintext[4:0];
                        // Latch key matrix in row-major order
                        kreg[0] <= key[44:40];
                        kreg[1] <= key[39:35];
                        kreg[2] <= key[34:30];
                        kreg[3] <= key[29:25];
                        kreg[4] <= key[24:20];
                        kreg[5] <= key[19:15];
                        kreg[6] <= key[14:10];
                        kreg[7] <= key[9:5];
                        kreg[8] <= key[4:0];
                        state   <= CALC;
                    end
                    else begin
                        state <= (state == DONE) ? DONE : IDLE;
                    end
                end

                CALC: begin
                    // Compute the un-reduced dot products for each row
                    for (i = 0; i < 3; i = i + 1) begin
                        sum[i] <= (kreg[i*3+0] * preg[0]) +
                                  (kreg[i*3+1] * preg[1]) +
                                  (kreg[i*3+2] * preg[2]);
                    end
                    state <= REDUCE;
                end

                REDUCE: begin
                    // Apply modulo 26 and map to 5-bit letter codes
                    ciphertext[14:10] <= 5'(sum[0] % 26);
                    ciphertext[9:5]   <= 5'(sum[1] % 26);
                    ciphertext[4:0]   <= 5'(sum[2] % 26);
                    state             <= DONE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

    assign done = (state == DONE);

endmodule
