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
        IDLE        = 2'b00,
        COMPUTE     = 2'b01,
        COMPUTE_MOD = 2'b10,
        DONE_ST     = 2'b11
    } state_t;

    state_t state, next_state;

    // Latched inputs
    logic [14:0] pt_reg;
    logic [44:0] key_reg;

    // Intermediate sums
    logic [11:0] sum0, sum1, sum2;
    // Modulo results
    logic [4:0]  c0, c1, c2;

    // Unpacked elements
    wire [4:0] P0  = pt_reg[14:10];
    wire [4:0] P1  = pt_reg[9:5];
    wire [4:0] P2  = pt_reg[4:0];

    wire [4:0] K00 = key_reg[44:40];
    wire [4:0] K01 = key_reg[39:35];
    wire [4:0] K02 = key_reg[34:30];
    wire [4:0] K10 = key_reg[29:25];
    wire [4:0] K11 = key_reg[24:20];
    wire [4:0] K12 = key_reg[19:15];
    wire [4:0] K20 = key_reg[14:10];
    wire [4:0] K21 = key_reg[9:5];
    wire [4:0] K22 = key_reg[4:0];

    // Next-state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE:        if (start) next_state = COMPUTE;
            COMPUTE:     next_state = COMPUTE_MOD;
            COMPUTE_MOD: next_state = DONE_ST;
            DONE_ST:     next_state = IDLE;
            default:     next_state = IDLE;
        endcase
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            pt_reg     <= 15'd0;
            key_reg    <= 45'd0;
            sum0       <= 12'd0;
            sum1       <= 12'd0;
            sum2       <= 12'd0;
            c0         <= 5'd0;
            c1         <= 5'd0;
            c2         <= 5'd0;
            ciphertext <= 15'd0;
            done       <= 1'b0;
        end else begin
            state <= next_state;
            done  <= 1'b0;
            case (state)
                IDLE: begin
                    if (start) begin
                        pt_reg  <= plaintext;
                        key_reg <= key;
                    end
                end
                COMPUTE: begin
                    sum0 <= (12'(K00) * 12'(P0)) + (12'(K01) * 12'(P1)) + (12'(K02) * 12'(P2));
                    sum1 <= (12'(K10) * 12'(P0)) + (12'(K11) * 12'(P1)) + (12'(K12) * 12'(P2));
                    sum2 <= (12'(K20) * 12'(P0)) + (12'(K21) * 12'(P1)) + (12'(K22) * 12'(P2));
                end
                COMPUTE_MOD: begin
                    c0 <= 5'(sum0 % 12'd26);
                    c1 <= 5'(sum1 % 12'd26);
                    c2 <= 5'(sum2 % 12'd26);
                end
                DONE_ST: begin
                    ciphertext <= {c0, c1, c2};
                    done       <= 1'b1;
                end
                default: ;
            endcase
        end
    end

endmodule
