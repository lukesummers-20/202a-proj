module fsm (
    input  wire IN,
    input  wire CLK,
    input  wire RST,
    output reg  MATCH
);

    // State encoding
    localparam [2:0] S0 = 3'd0,  // no useful prefix
                     S1 = 3'd1,  // "1"
                     S2 = 3'd2,  // "10"
                     S3 = 3'd3,  // "100"
                     S4 = 3'd4;  // "1001"

    reg [2:0] state, next_state;

    // State register (synchronous operation, asynchronous reset)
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
            S1: next_state = IN ? S1 : S2;
            S2: next_state = IN ? S1 : S3;
            S3: next_state = IN ? S4 : S0;
            S4: next_state = IN ? S1 : S2;  // "10011" -> suffix "1" ; "10010" -> suffix "10"
            default: next_state = S0;
        endcase
    end

    // Mealy output logic: MATCH is asserted in the same cycle as the
    // final IN=1 of the sequence 1,0,0,1,1. Overlapping matches are supported.
    always @(*) begin
        if (RST)
            MATCH = 1'b0;
        else
            MATCH = (state == S4) && IN;
    end

endmodule
