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
        FINISH  = 2'd3
    } state_t;

    state_t state;

    logic [14:0] pt_reg;
    logic [44:0] key_reg;
    logic [11:0] sum0, sum1, sum2;

    // Unpacked elements from latched registers
    logic [4:0] P0, P1, P2;
    logic [4:0] K00, K01, K02, K10, K11, K12, K20, K21, K22;

    assign P0  = pt_reg[14:10];
    assign P1  = pt_reg[9:5];
    assign P2  = pt_reg[4:0];

    assign K00 = key_reg[44:40];
    assign K01 = key_reg[39:35];
    assign K02 = key_reg[34:30];
    assign K10 = key_reg[29:25];
    assign K11 = key_reg[24:20];
    assign K12 = key_reg[19:15];
    assign K20 = key_reg[14:10];
    assign K21 = key_reg[9:5];
    assign K22 = key_reg[4:0];

    logic [11:0] s0_c, s1_c, s2_c;
    assign s0_c = K00 * P0 + K01 * P1 + K02 * P2;
    assign s1_c = K10 * P0 + K11 * P1 + K12 * P2;
    assign s2_c = K20 * P0 + K21 * P1 + K22 * P2;

    logic [11:0] m0, m1, m2;
    assign m0 = sum0 % 12'd26;
    assign m1 = sum1 % 12'd26;
    assign m2 = sum2 % 12'd26;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            pt_reg     <= '0;
            key_reg    <= '0;
            sum0       <= '0;
            sum1       <= '0;
            sum2       <= '0;
            ciphertext <= '0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        pt_reg  <= plaintext;
                        key_reg <= key;
                        state   <= COMPUTE;
                    end
                end
                COMPUTE: begin
                    done  <= 1'b0;
                    sum0  <= s0_c;
                    sum1  <= s1_c;
                    sum2  <= s2_c;
                    state <= MODULO;
                end
                MODULO: begin
                    ciphertext <= {m0[4:0], m1[4:0], m2[4:0]};
                    done       <= 1'b1;
                    state      <= FINISH;
                end
                FINISH: begin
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
