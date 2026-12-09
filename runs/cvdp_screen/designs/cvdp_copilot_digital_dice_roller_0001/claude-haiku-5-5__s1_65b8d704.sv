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

    // Counter: cycles 1..6 on every clock edge while button is HIGH
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            counter <= 3'd1;
        else if (button)
            counter <= (counter == 3'd6) ? 3'd1 : counter + 3'd1;
    end

    // Output register: latches the last rolled value when button is released
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            dice_value <= 3'b000;
        else if (state == ROLLING && !button)
            dice_value <= counter;
    end

endmodule
