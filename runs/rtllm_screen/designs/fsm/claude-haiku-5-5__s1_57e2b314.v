module fsm (
    input  wire IN,
    input  wire CLK,
    input  wire RST,
    output wire MATCH
);

    // State encoding: each state is the longest matched prefix of 10011
    localparam [2:0] S0 = 3'd0; // no prefix matched
    localparam [2:0] S1 = 3'd1; // "1"
    localparam [2:0] S2 = 3'd2; // "10"
    localparam [2:0] S3 = 3'd3; // "100"
    localparam [2:0] S4 = 3'd4; // "1001"

    reg [2:0] state, next_state;

    // State register
    always @(posedge CLK or posedge RST) begin
        if (RST)
            state <= S0;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection, KMP-style)
    always @(*) begin
        case (state)
            S0: next_state = IN ? S1 : S0;
            S1: next_state = IN ? S1 : S2;
            S2: next_state = IN ? S1 : S3;
            S3: next_state = IN ? S4 : S0;
            S4: next_state = IN ? S1 : S2; // "10011" -> keep "1"; "10010" -> keep "10"
            default: next_state = S0;
        endcase
    end

    // Mealy output: depends on current state and input IN.
    // Asserted in the same cycle as the final '1' of the sequence 10011.
    // Forced to 0 while reset is active.
    assign MATCH = (~RST) && (state == S4) && IN;

endmodule
