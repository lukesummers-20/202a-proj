module hill_cipher (
    input  logic        clk,
    input  logic        reset,
    input  logic        start,
    input  logic [14:0] plaintext,
    input  logic [44:0] key,
    output logic [14:0] ciphertext,
    output logic        done
);

    typedef enum logic [2:0] {
        IDLE    = 3'd0,
        LOAD    = 3'd1,
        MUL     = 3'd2,
        ACC     = 3'd3,
        DONE_ST = 3'd4
    } state_t;

    state_t state;

    logic [4:0] pr [0:2];   // plaintext vector
    logic [4:0] kr [0:8];   // key matrix, row-major: kr[i*3+j] = K_ij
    logic [9:0] pd [0:8];   // partial products K_ij * P_j

    // Row sum of three 10-bit products, reduced modulo 26
    function automatic logic [4:0] row_mod26(input logic [9:0] a,
                                             input logic [9:0] b,
                                             input logic [9:0] c);
        logic [11:0] s;
        begin
            s = 12'(a) + 12'(b) + 12'(c);
            row_mod26 = 5'(s % 12'd26);
        end
    endfunction

    assign done = (state == DONE_ST);

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state      <= IDLE;
            ciphertext <= 15'd0;
            pr[0]      <= 5'd0;
            pr[1]      <= 5'd0;
            pr[2]      <= 5'd0;
            kr[0]      <= 5'd0;
            kr[1]      <= 5'd0;
            kr[2]      <= 5'd0;
            kr[3]      <= 5'd0;
            kr[4]      <= 5'd0;
            kr[5]      <= 5'd0;
            kr[6]      <= 5'd0;
            kr[7]      <= 5'd0;
            kr[8]      <= 5'd0;
            pd[0]      <= 10'd0;
            pd[1]      <= 10'd0;
            pd[2]      <= 10'd0;
            pd[3]      <= 10'd0;
            pd[4]      <= 10'd0;
            pd[5]      <= 10'd0;
            pd[6]      <= 10'd0;
            pd[7]      <= 10'd0;
            pd[8]      <= 10'd0;
        end else begin
            case (state)
                IDLE: begin
                    if (start)
                        state <= LOAD;
                end

                // Cycle 1: latch inputs
                LOAD: begin
                    pr[0] <= plaintext[14:10];
                    pr[1] <= plaintext[9:5];
                    pr[2] <= plaintext[4:0];

                    kr[0] <= key[44:40];
                    kr[1] <= key[39:35];
                    kr[2] <= key[34:30];
                    kr[3] <= key[29:25];
                    kr[4] <= key[24:20];
                    kr[5] <= key[19:15];
                    kr[6] <= key[14:10];
                    kr[7] <= key[9:5];
                    kr[8] <= key[4:0];

                    state <= MUL;
                end

                // Cycle 2: partial products
                MUL: begin
                    for (int r = 0; r < 3; r++) begin
                        for (int c = 0; c < 3; c++) begin
                            pd[r*3+c] <= 10'(kr[r*3+c]) * 10'(pr[c]);
                        end
                    end
                    state <= ACC;
                end

                // Cycle 3: row accumulation and modulo 26
                ACC: begin
                    ciphertext <= {
                        row_mod26(pd[0], pd[1], pd[2]),
                        row_mod26(pd[3], pd[4], pd[5]),
                        row_mod26(pd[6], pd[7], pd[8])
                    };
                    state <= DONE_ST;
                end

                DONE_ST: begin
                    if (start)
                        state <= LOAD;
                    else
                        state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
