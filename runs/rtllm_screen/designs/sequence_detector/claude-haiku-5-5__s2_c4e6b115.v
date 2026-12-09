module sequence_detector (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output wire sequence_detected
);

    // State encoding
    localparam [2:0] IDLE = 3'd0,
                     S1   = 3'd1,
                     S2   = 3'd2,
                     S3   = 3'd3,
                     S4   = 3'd4;

    reg [2:0] state, next_state;

    // State register with active-low asynchronous reset
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection of 1001)
    always @(*) begin
        case (state)
            IDLE: next_state = data_in ? S1 : IDLE;   // "1"
            S1:   next_state = data_in ? S1 : S2;     // "1" -> "10" or "11"
            S2:   next_state = data_in ? S1 : S3;     // "10" -> "101" or "100"
            S3:   next_state = data_in ? S4 : IDLE;   // "100" -> "1001" or "1000"
            S4:   next_state = data_in ? S1 : S2;     // "1001" -> "10011" or "10010"
            default: next_state = IDLE;
        endcase
    end

    // Moore output: high while in the final state
    assign sequence_detected = (state == S4);

endmodule
