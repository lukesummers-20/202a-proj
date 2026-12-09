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
        DONE_ST = 2'd3
    } state_t;

    state_t state;
    logic [14:0] p_q;
    logic [44:0] k_q;

    // Unpack latched inputs
    logic [4:0] p0, p1, p2;
    logic [4:0] k00, k01, k02, k10, k11, k12, k20, k21, k22;
    assign p0  = p_q[14:10];
    assign p1  = p_q[9:5];
    assign p2  = p_q[4:0];
    assign k00 = k_q[44:40];
    assign k01 = k_q[39:35];
    assign k02 = k_q[34:30];
    assign k10 = k_q[29:25];
    assign k11 = k_q[24:20];
    assign k12 = k_q[19:15];
    assign k20 = k_q[14:10];
    assign k21 = k_q[9:5];
    assign k22 = k_q[4:0];

    // Combinational Hill cipher computation
    logic [11:0] s0, s1, s2;
    logic [4:0]  c0, c1, c2;

    always_comb begin
        s0 = 12'(k00 * p0) + 12'(k01 * p1) + 12'(k02 * p2);
        s1 = 12'(k10 * p0) + 12'(k11 * p1) + 12'(k12 * p2);
        s2 = 12'(k20 * p0) + 12'(k21 * p1) + 12'(k22 * p2);
        c0 = 5'(s0 % 12'd26);
        c1 = 5'(s1 % 12'd26);
        c2 = 5'(s2 % 12'd26);
    end

    // Sequential control and output registers
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            p_q        <= '0;
            k_q        <= '0;
            ciphertext <= '0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        p_q   <= plaintext;
                        k_q   <= key;
                        state <= ST1;
                    end
                end

                ST1: begin
                    done  <= 1'b0;
                    state <= ST2;
                end

                ST2: begin
                    ciphertext <= {c0, c1, c2};
                    done       <= 1'b1;
                    state      <= DONE_ST;
                end

                DONE_ST: begin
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
