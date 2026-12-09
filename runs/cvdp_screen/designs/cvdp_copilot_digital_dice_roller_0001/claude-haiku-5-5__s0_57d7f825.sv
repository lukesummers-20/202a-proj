module digital_dice_roller (
    input  wire       clk,
    input  wire       reset_n,
    input  wire       button,
    output reg  [2:0] dice_value
);

    // FSM state encoding
    localparam STATE_IDLE    = 1'b0;
    localparam STATE_ROLLING = 1'b1;

    reg       state;
    reg       next_state;
    reg [2:0] counter;

    // State register (asynchronous active-low reset)
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            state <= STATE_IDLE;
        else
            state <= next_state;
    end

    // Next-state logic
    always @(*) begin
        next_state = state;
        case (state)
            STATE_IDLE: begin
                if (button)
                    next_state = STATE_ROLLING;
            end
            STATE_ROLLING: begin
                if (!button)
                    next_state = STATE_IDLE;
            end
            default: next_state = STATE_IDLE;
        endcase
    end

    // Counter: cycles 1..6 while ROLLING, holds otherwise
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            counter <= 3'd1;
        end else if (state == STATE_ROLLING) begin
            if (counter == 3'd6)
                counter <= 3'd1;
            else
                counter <= counter + 3'd1;
        end
    end

    // Output register: latch the last rolled value when button is released
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            dice_value <= 3'b000;
        end else if (state == STATE_ROLLING && !button) begin
            dice_value <= counter;
        end
    end

endmodule
