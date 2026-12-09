module fsm (
    input  wire IN,
    input  wire CLK,
    input  wire RST,
    output wire MATCH
);

    // State encoding: each state = longest suffix of input that is a prefix of 10011
    localparam [2:0] S0 = 3'd0,   // no useful prefix
                     S1 = 3'd1,   // "1"
                     S2 = 3'd2,   // "10"
                     S3 = 3'd3,   // "100"
                     S4 = 3'd4;   // "1001"

    reg [2:0] state, next_state;

    // State register: asynchronous reset
    always @(posedge CLK or posedge RST) begin
        if (RST)
            state <= S0;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection, supports continuous input)
    always @(*) begin
        case (state)
            S0: next_state = IN ? S1 : S0;
            S1: next_state = IN ? S1 : S2;
            S2: next_state = IN ? S1 : S3;
            S3: next_state = IN ? S4 : S0;
            S4: next_state = IN ? S1 : S2;   // "10011" -> suffix "1" = S1; "10010" -> "10" = S2
            default: next_state = S0;
        endcase
    end

    // Mealy output: asserted in the same cycle as the last IN=1 of the pattern
    // Gated by RST so MATCH is forced to 0 while reset is active.
    assign MATCH = (~RST) & (state == S4) & IN;

endmodule
