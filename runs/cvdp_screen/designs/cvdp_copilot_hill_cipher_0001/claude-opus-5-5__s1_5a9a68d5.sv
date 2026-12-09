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
        DONE        = 2'b11
    } state_t;

    state_t state, next_state;

    // Plaintext letters
    logic [4:0] P0, P1, P2;
    // Key elements
    logic [4:0] K00, K01, K02, K10, K11, K12, K20, K21, K22;

    assign P0  = plaintext[14:10];
    assign P1  = plaintext[9:5];
    assign P2  = plaintext[4:0];

    assign K00 = key[44:40];
    assign K01 = key[39:35];
    assign K02 = key[34:30];
    assign K10 = key[29:25];
    assign K11 = key[24:20];
    assign K12 = key[19:15];
    assign K20 = key[14:10];
    assign K21 = key[9:5];
    assign K22 = key[4:0];

    logic [11:0] temp0, temp1, temp2;
    logic [4:0]  C0, C1, C2;

    // State register
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE:        if (start) next_state = COMPUTE;
            COMPUTE:     next_state = COMPUTE_MOD;
            COMPUTE_MOD: next_state = DONE;
            DONE:        next_state = IDLE;
            default:     next_state = IDLE;
        endcase
    end

    // Datapath
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            temp0 <= 12'd0;
            temp1 <= 12'd0;
            temp2 <= 12'd0;
            C0    <= 5'd0;
            C1    <= 5'd0;
            C2    <= 5'd0;
        end else begin
            case (state)
                COMPUTE: begin
                    temp0 <= K00*P0 + K01*P1 + K02*P2;
                    temp1 <= K10*P0 + K11*P1 + K12*P2;
                    temp2 <= K20*P0 + K21*P1 + K22*P2;
                end
                COMPUTE_MOD: begin
                    C0 <= temp0 % 12'd26;
                    C1 <= temp1 % 12'd26;
                    C2 <= temp2 % 12'd26;
                end
                default: ;
            endcase
        end
    end

    assign ciphertext = {C0, C1, C2};
    assign done       = (state == DONE);

endmodule
