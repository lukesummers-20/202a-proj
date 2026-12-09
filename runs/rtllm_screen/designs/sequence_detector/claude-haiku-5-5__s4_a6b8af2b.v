module sequence_detector (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output wire sequence_detected
);

    // State encoding
    localparam [2:0] IDLE = 3'd0,  // No prefix matched
                     S1   = 3'd1,  // "1" detected
                     S2   = 3'd2,  // "10" detected
                     S3   = 3'd3,  // "100" detected
                     S4   = 3'd4;  // "1001" detected

    reg [2:0] state, next_state;

    // State register with asynchronous active-low reset
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection)
    always @(*) begin
        case (state)
            IDLE: next_state = data_in ? S1 : IDLE;
            S1:   next_state = data_in ? S1 : S2;
            S2:   next_state = data_in ? S1 : S3;
            S3:   next_state = data_in ? S4 : IDLE;
            S4:   next_state = data_in ? S1 : S2;
            default: next_state = IDLE;
        endcase
    end

    // Moore output: high while in the final state S4
    assign sequence_detected = (state == S4);

endmodule
