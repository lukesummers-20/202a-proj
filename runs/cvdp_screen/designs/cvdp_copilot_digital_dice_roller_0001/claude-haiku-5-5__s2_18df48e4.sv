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

    state_t      state;
    logic [2:0]  counter;

    // Wrap-around next value: 1 -> 2 -> ... -> 6 -> 1
    function automatic logic [2:0] next_face(input logic [2:0] val);
        if (val >= 3'd6)
            next_face = 3'd1;
        else
            next_face = val + 3'd1;
    endfunction

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state      <= IDLE;
            counter    <= 3'd1;
            dice_value <= 3'd0;
        end else begin
            case (state)
                IDLE: begin
                    if (button) begin
                        state   <= ROLLING;
                        counter <= next_face(counter);
                    end
                end

                ROLLING: begin
                    if (button) begin
                        counter <= next_face(counter);
                    end else begin
                        state      <= IDLE;
                        dice_value <= counter;
                    end
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
