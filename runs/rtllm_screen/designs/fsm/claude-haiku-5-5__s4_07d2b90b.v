module fsm (
    input  wire IN,
    input  wire CLK,
    input  wire RST,
    output wire MATCH
);

    // State encoding: each state is the longest prefix of 10011
    // matched so far (overlapping detection enabled).
    localparam [2:0] S0 = 3'd0, // no useful prefix
                     S1 = 3'd1, // "1"
                     S2 = 3'd2, // "10"
                     S3 = 3'd3, // "100"
                     S4 = 3'd4; // "1001"

    reg [2:0] state, next_state;

    // State register with asynchronous reset
    always @(posedge CLK or posedge RST) begin
        if (RST)
            state <= S0;
        else
            state <= next_state;
    end

    // Next-state logic
    always @(*) begin
        case (state)
            S0: next_state = IN ? S1 : S0;
            S1: next_state = IN ? S1 : S2;   // "11" -> "1"
            S2: next_state = IN ? S1 : S3;   // "101" -> "1", "100" -> "100"
            S3: next_state = IN ? S4 : S0;   // "1001", "1000" -> none
            S4: next_state = IN ? S1 : S2;   // "10011" -> "1" (overlap), "10010" -> "10"
            default: next_state = S0;
        endcase
    end

    // Mealy output: asserted on the cycle the last '1' of 10011 is applied
    wire match_cond = (state == S4) & IN;

    // Force MATCH low while reset is active
    assign MATCH = match_cond & ~RST;

endmodule
