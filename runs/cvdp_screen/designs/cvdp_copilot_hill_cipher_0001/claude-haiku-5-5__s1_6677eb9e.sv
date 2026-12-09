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
        IDLE  = 2'd0,
        ROW0  = 2'd1,
        ROW1  = 2'd2,
        ROW2  = 2'd3
    } state_t;

    state_t      state;
    logic [44:0] key_q;
    logic [14:0] pt_q;

    // Modulo-26 dot product of one key row with the plaintext vector
    function automatic logic [4:0] dot3_mod26(
        input logic [4:0] k0, input logic [4:0] k1, input logic [4:0] k2,
        input logic [4:0] p0, input logic [4:0] p1, input logic [4:0] p2
    );
        logic [11:0] sum;
        begin
            sum = ({7'd0, k0} * {7'd0, p0}) +
                  ({7'd0, k1} * {7'd0, p1}) +
                  ({7'd0, k2} * {7'd0, p2});
            dot3_mod26 = 5'(sum % 12'd26);
        end
    endfunction

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            key_q      <= '0;
            pt_q       <= '0;
            ciphertext <= '0;
            done       <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        key_q <= key;
                        pt_q  <= plaintext;
                        done  <= 1'b0;
                        state <= ROW0;
                    end
                end

                ROW0: begin
                    // C0 = K00*P0 + K01*P1 + K02*P2
                    ciphertext[14:10] <= dot3_mod26(
                        key_q[44:40], key_q[39:35], key_q[34:30],
                        pt_q[14:10],  pt_q[9:5],    pt_q[4:0]);
                    state <= ROW1;
                end

                ROW1: begin
                    // C1 = K10*P0 + K11*P1 + K12*P2
                    ciphertext[9:5] <= dot3_mod26(
                        key_q[29:25], key_q[24:20], key_q[19:15],
                        pt_q[14:10],  pt_q[9:5],    pt_q[4:0]);
                    state <= ROW2;
                end

                ROW2: begin
                    // C2 = K20*P0 + K21*P1 + K22*P2
                    ciphertext[4:0] <= dot3_mod26(
                        key_q[14:10], key_q[9:5], key_q[4:0],
                        pt_q[14:10],  pt_q[9:5],  pt_q[4:0]);
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
