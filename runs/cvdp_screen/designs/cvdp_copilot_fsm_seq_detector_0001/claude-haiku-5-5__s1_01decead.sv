module fsm_seq_detector (
    input  bit   clk_in,        // Clock input (rising-edge active)
    input  logic rst_in,        // Asynchronous active-high reset
    input  logic seq_in,        // Serial input bit stream
    output logic seq_detected   // High for one clock cycle when 10110001 is detected
);

    // State encoding: each state represents the length of the matched prefix
    typedef enum logic [2:0] {
        S0 = 3'd0,   // ""
        S1 = 3'd1,   // "1"
        S2 = 3'd2,   // "10"
        S3 = 3'd3,   // "101"
        S4 = 3'd4,   // "1011"
        S5 = 3'd5,   // "10110"
        S6 = 3'd6,   // "101100"
        S7 = 3'd7    // "1011000"
    } state_t;

    state_t cur_state, next_state;
    logic   seq_detected_w;

    // State register: asynchronous reset to S0
    always_ff @(posedge clk_in or posedge rst_in) begin
        if (rst_in)
            cur_state <= S0;
        else
            cur_state <= next_state;
    end

    // Next state logic (KMP-style overlap handling) and output logic
    always_comb begin
        next_state      = S0;
        seq_detected_w  = 1'b0;

        case (cur_state)
            S0: next_state = seq_in ? S1 : S0;
            S1: next_state = seq_in ? S1 : S2;
            S2: next_state = seq_in ? S3 : S0;
            S3: next_state = seq_in ? S4 : S2;
            S4: next_state = seq_in ? S1 : S5;
            S5: next_state = seq_in ? S3 : S6;
            S6: next_state = seq_in ? S1 : S7;
            S7: begin
                if (seq_in) begin
                    next_state     = S1;   // overlap: suffix "1" is a valid prefix start
                    seq_detected_w = 1'b1;
                end else begin
                    next_state     = S0;
                end
            end
            default: next_state = S0;
        endcase
    end

    // Registered output, synchronized to clk_in, asynchronously cleared by rst_in
    always_ff @(posedge clk_in or posedge rst_in) begin
        if (rst_in)
            seq_detected <= 1'b0;
        else
            seq_detected <= seq_detected_w;
    end

endmodule
