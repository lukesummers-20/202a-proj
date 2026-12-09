module digital_dice_roller (
    input  logic       clk,
    input  logic       reset_n,
    input  logic       button,
    output logic [2:0] dice_value
);

    // FSM state encoding
    typedef enum logic [0:0] {
        IDLE    = 1'b0,
        ROLLING = 1'b1
    } state_t;

    state_t      state, next_state;
    logic [2:0]  counter;

    // State register (asynchronous active-low reset)
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (button)
                    next_state = ROLLING;
            end
            ROLLING: begin
                if (!button)
                    next_state = IDLE;
            end
            default: next_state = IDLE;
        endcase
    end

    // Counter: cycles 1..6 while rolling, holds otherwise
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            counter <= 3'd1;
        end else if (state == ROLLING) begin
            if (counter >= 3'd6 || counter == 3'd0)
                counter <= 3'd1;
            else
                counter <= counter + 3'd1;
        end
    end

    // Output register: latch last rolled value when button is released
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            dice_value <= 3'd0;
        end else if (state == ROLLING && !button) begin
            dice_value <= counter;
        end
    end

endmodule
