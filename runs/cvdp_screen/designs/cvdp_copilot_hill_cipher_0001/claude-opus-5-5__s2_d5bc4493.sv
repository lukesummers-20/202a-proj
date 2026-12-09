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
        IDLE    = 2'd0,
        COMPUTE = 2'd1,
        MODULO  = 2'd2,
        OUTPUT  = 2'd3
    } state_t;

    state_t state;

    // Plaintext elements
    logic [4:0] p0, p1, p2;
    // Key elements
    logic [4:0] k00, k01, k02, k10, k11, k12, k20, k21, k22;

    assign p0  = plaintext[14:10];
    assign p1  = plaintext[9:5];
    assign p2  = plaintext[4:0];

    assign k00 = key[44:40];
    assign k01 = key[39:35];
    assign k02 = key[34:30];
    assign k10 = key[29:25];
    assign k11 = key[24:20];
    assign k12 = key[19:15];
    assign k20 = key[14:10];
    assign k21 = key[9:5];
    assign k22 = key[4:0];

    // Combinational sums (max 3*31*31 = 2883 -> 12 bits)
    logic [11:0] sum0_c, sum1_c, sum2_c;
    assign sum0_c = k00 * p0 + k01 * p1 + k02 * p2;
    assign sum1_c = k10 * p0 + k11 * p1 + k12 * p2;
    assign sum2_c = k20 * p0 + k21 * p1 + k22 * p2;

    // Registered intermediate values
    logic [11:0] sum0_r, sum1_r, sum2_r;
    logic [4:0]  c0_r, c1_r, c2_r;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            sum0_r     <= '0;
            sum1_r     <= '0;
            sum2_r     <= '0;
            c0_r       <= '0;
            c1_r       <= '0;
            c2_r       <= '0;
            ciphertext <= '0;
            done       <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    if (start) begin
                        sum0_r <= sum0_c;
                        sum1_r <= sum1_c;
                        sum2_r <= sum2_c;
                        state  <= COMPUTE;
                    end
                end
                COMPUTE: begin
                    c0_r  <= 5'(sum0_r % 12'd26);
                    c1_r  <= 5'(sum1_r % 12'd26);
                    c2_r  <= 5'(sum2_r % 12'd26);
                    state <= MODULO;
                end
                MODULO: begin
                    ciphertext <= {c0_r, c1_r, c2_r};
                    done       <= 1'b1;
                    state      <= OUTPUT;
                end
                OUTPUT: begin
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule
