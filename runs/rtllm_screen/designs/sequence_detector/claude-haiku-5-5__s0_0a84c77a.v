module sequence_detector (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  sequence_detected
);

    // State encoding
    localparam [2:0] IDLE = 3'd0,
                     S1   = 3'd1,   // "1"
                     S2   = 3'd2,   // "10"
                     S3   = 3'd3,   // "100"
                     S4   = 3'd4;   // "1001"

    reg [2:0] state, next_state;

    // State register with active-low asynchronous... synchronous reset
    always @(posedge clk) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic (overlapping detection supported)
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

    // Output logic (Moore: asserted while in S4)
    always @(posedge clk) begin
        if (!rst_n)
            sequence_detected <= 1'b0;
        else
            sequence_detected <= (next_state == S4);
    end

endmodule
