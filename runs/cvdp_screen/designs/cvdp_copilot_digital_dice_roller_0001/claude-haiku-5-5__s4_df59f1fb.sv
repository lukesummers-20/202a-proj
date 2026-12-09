module digital_dice_roller (
    input  logic       clk,        // System clock, FSM and counter update on rising edge
    input  logic       reset_n,    // Asynchronous active-LOW reset
    input  logic       button,     // HIGH: roll (cycle 1..6), LOW: hold last value
    output logic [2:0] dice_value  // Dice result, valid range 1..6 (000 after reset)
);

    // FSM state encoding
    typedef enum logic [0:0] {
        IDLE    = 1'b0,
        ROLLING = 1'b1
    } state_t;

    state_t      state, next_state;
    logic [2:0]  counter;

    // State register and datapath (asynchronous active-LOW reset)
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state      <= IDLE;
            counter    <= 3'd1;
            dice_value <= 3'd0;
        end else begin
            state <= next_state;

            // Counter cycles 1..6 while ROLLING, held at 1 while IDLE
            case (state)
                ROLLING: begin
                    if (counter == 3'd6)
                        counter <= 3'd1;
                    else
                        counter <= counter + 3'd1;
                end
                default: begin
                    counter <= 3'd1;
                end
            endcase

            // Latch the last value shown during ROLLING when button is released
            if (state == ROLLING && next_state == IDLE)
                dice_value <= counter;
        end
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

endmodule
