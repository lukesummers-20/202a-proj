module fsm (
    input  wire IN,
    input  wire CLK,
    input  wire RST,
    output wire MATCH
);

    // State encoding: each state represents the longest suffix of the
    // input stream that is a prefix of the pattern 10011.
    localparam [2:0] S0 = 3'd0; // no useful prefix matched
    localparam [2:0] S1 = 3'd1; // "1"
    localparam [2:0] S2 = 3'd2; // "10"
    localparam [2:0] S3 = 3'd3; // "100"
    localparam [2:0] S4 = 3'd4; // "1001"

    reg [2:0] state, next_state;

    // State register (synchronous to CLK, reset by RST)
    always @(posedge CLK) begin
        if (RST)
            state <= S0;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection with loop back)
    always @(*) begin
        case (state)
            S0: next_state = IN ? S1 : S0;
            S1: next_state = IN ? S1 : S2;
            S2: next_state = IN ? S1 : S3;
            S3: next_state = IN ? S4 : S0;
            S4: next_state = IN ? S1 : S2; // "10011" -> suffix "1"; "10010" -> suffix "10"
            default: next_state = S0;
        endcase
    end

    // Mealy output: asserted in the same cycle the final '1' of 10011 is applied
    assign MATCH = ~RST & (state == S4) & IN;

endmodule
