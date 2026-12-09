module vending_machine (
    input  logic       clk,
    input  logic       rst,
    input  logic       item_button,
    input  logic [2:0] item_selected,
    input  logic [3:0] coin_input,
    input  logic       cancel,
    output logic       dispense_item,
    output logic       return_change,
    output logic [4:0] item_price,
    output logic [4:0] change_amount,
    output logic [2:0] dispense_item_id,
    output logic       error,
    output logic       return_money
);

    typedef enum logic [2:0] {
        IDLE               = 3'd0,
        ITEM_SELECTION     = 3'd1,
        PAYMENT_VALIDATION = 3'd2,
        DISPENSING_ITEM    = 3'd3,
        RETURN_CHANGE      = 3'd4,
        RETURN_MONEY       = 3'd5
    } state_t;

    state_t     state;
    logic [4:0] coins_accumulated;
    logic       item_button_prev;
    logic       cancel_prev;

    wire item_button_rise = item_button & ~item_button_prev;
    wire cancel_rise      = cancel & ~cancel_prev;

    wire coin_valid = (coin_input == 4'd1) || (coin_input == 4'd2) ||
                      (coin_input == 4'd5) || (coin_input == 4'd10);

    wire [5:0] new_total = {1'b0, coins_accumulated} + {2'b00, coin_input};

    function automatic logic [4:0] price_of(input logic [2:0] id);
        case (id)
            3'b001:  price_of = 5'd5;
            3'b010:  price_of = 5'd10;
            3'b011:  price_of = 5'd15;
            3'b100:  price_of = 5'd20;
            default: price_of = 5'd0;
        endcase
    endfunction

    wire item_valid = (item_selected >= 3'b001) && (item_selected <= 3'b100);

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state             <= IDLE;
            coins_accumulated <= 5'd0;
            item_button_prev  <= 1'b0;
            cancel_prev       <= 1'b0;
            dispense_item     <= 1'b0;
            return_change     <= 1'b0;
            item_price        <= 5'd0;
            change_amount     <= 5'd0;
            dispense_item_id  <= 3'd0;
            error             <= 1'b0;
            return_money      <= 1'b0;
        end else begin
            item_button_prev <= item_button;
            cancel_prev      <= cancel;

            // default single-cycle pulses
            dispense_item <= 1'b0;
            return_change <= 1'b0;
            error         <= 1'b0;
            return_money  <= 1'b0;

            case (state)
                IDLE: begin
                    item_price        <= 5'd0;
                    change_amount     <= 5'd0;
                    dispense_item_id  <= 3'd0;
                    coins_accumulated <= 5'd0;
                    if (item_button_rise) begin
                        state <= ITEM_SELECTION;
                    end else if (coin_input != 4'd0) begin
                        error             <= 1'b1;
                        coins_accumulated <= {1'b0, coin_input};
                        state             <= RETURN_MONEY;
                    end
                end

                ITEM_SELECTION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_input != 4'd0) begin
                        error             <= 1'b1;
                        coins_accumulated <= {1'b0, coin_input};
                        state             <= RETURN_MONEY;
                    end else if (item_selected != 3'b000) begin
                        if (item_valid) begin
                            item_price       <= price_of(item_selected);
                            dispense_item_id <= item_selected;
                            state            <= PAYMENT_VALIDATION;
                        end else begin
                            error <= 1'b1;
                            state <= RETURN_MONEY;
                        end
                    end
                end

                PAYMENT_VALIDATION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_input != 4'd0) begin
                        if (coin_valid) begin
                            coins_accumulated <= new_total[4:0];
                            if (new_total >= {1'b0, item_price})
                                state <= DISPENSING_ITEM;
                        end else begin
                            error             <= 1'b1;
                            return_money      <= 1'b1;
                            coins_accumulated <= 5'd0;
                            item_price        <= 5'd0;
                            dispense_item_id  <= 3'd0;
                            change_amount     <= 5'd0;
                            state             <= IDLE;
                        end
                    end
                end

                DISPENSING_ITEM: begin
                    dispense_item <= 1'b1;
                    if (coins_accumulated > item_price) begin
                        change_amount <= coins_accumulated - item_price;
                        state         <= RETURN_CHANGE;
                    end else begin
                        change_amount <= 5'd0;
                        state         <= IDLE;
                    end
                end

                RETURN_CHANGE: begin
                    return_change     <= 1'b1;
                    coins_accumulated <= 5'd0;
                    state             <= IDLE;
                end

                RETURN_MONEY: begin
                    return_money      <= (coins_accumulated != 5'd0);
                    coins_accumulated <= 5'd0;
                    item_price        <= 5'd0;
                    dispense_item_id  <= 3'd0;
                    change_amount     <= 5'd0;
                    state             <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
