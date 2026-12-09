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
        IDLE,
        ITEM_SELECTION,
        PAYMENT_VALIDATION,
        DISPENSING_ITEM,
        RETURN_CHANGE,
        RETURN_MONEY
    } state_t;

    state_t state;

    logic        item_button_d;
    logic        cancel_d;
    logic [7:0]  coins_accumulated;

    // Edge detection for toggle-style inputs
    logic item_rise;
    logic cancel_rise;
    assign item_rise   = item_button & ~item_button_d;
    assign cancel_rise = cancel      & ~cancel_d;

    // Coin and item validation
    logic coin_present;
    logic valid_coin;
    logic valid_item;
    assign coin_present = (coin_input != 4'd0);
    assign valid_coin   = (coin_input == 4'd1)  || (coin_input == 4'd2) ||
                          (coin_input == 4'd5)  || (coin_input == 4'd10);
    // Item ID 3'b000 is treated as "no selection" (idle bus), not as an error
    assign valid_item   = (item_selected >= 3'd1) && (item_selected <= 3'd4);

    // Price lookup for the four defined items
    function automatic logic [4:0] price_of(input logic [2:0] id);
        case (id)
            3'd1:    price_of = 5'd5;
            3'd2:    price_of = 5'd10;
            3'd3:    price_of = 5'd15;
            3'd4:    price_of = 5'd20;
            default: price_of = 5'd0;
        endcase
    endfunction

    logic [7:0] sum_next;
    assign sum_next = coins_accumulated + {4'd0, coin_input};

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state              <= IDLE;
            item_button_d      <= 1'b0;
            cancel_d           <= 1'b0;
            coins_accumulated  <= 8'd0;
            dispense_item      <= 1'b0;
            return_change      <= 1'b0;
            item_price         <= 5'd0;
            change_amount      <= 5'd0;
            dispense_item_id   <= 3'd0;
            error              <= 1'b0;
            return_money       <= 1'b0;
        end else begin
            item_button_d <= item_button;
            cancel_d      <= cancel;

            // One-cycle pulses default low every cycle
            dispense_item <= 1'b0;
            return_change <= 1'b0;
            error         <= 1'b0;
            return_money  <= 1'b0;

            case (state)
                // ---------------------------------------------------------
                IDLE: begin
                    // Clear transaction registers while idle
                    coins_accumulated <= 8'd0;
                    item_price        <= 5'd0;
                    change_amount     <= 5'd0;
                    dispense_item_id  <= 3'd0;

                    if (coin_present) begin
                        // Coins inserted before item selection
                        error        <= 1'b1;
                        return_money <= 1'b0;
                        state        <= RETURN_MONEY;
                    end else if (item_rise) begin
                        state <= ITEM_SELECTION;
                    end
                end

                // ---------------------------------------------------------
                ITEM_SELECTION: begin
                    if (cancel_rise || coin_present) begin
                        error        <= 1'b1;
                        return_money <= (coins_accumulated != 0);
                        state        <= RETURN_MONEY;
                    end else if (valid_item) begin
                        item_price       <= price_of(item_selected);
                        dispense_item_id <= item_selected;
                        state            <= PAYMENT_VALIDATION;
                    end else if (item_selected != 3'd0) begin
                        // Invalid item ID
                        error        <= 1'b1;
                        return_money <= (coins_accumulated != 0);
                        state        <= RETURN_MONEY;
                    end
                end

                // ---------------------------------------------------------
                PAYMENT_VALIDATION: begin
                    if (cancel_rise || (coin_present && !valid_coin)) begin
                        error        <= 1'b1;
                        return_money <= (coins_accumulated != 0);
                        state        <= RETURN_MONEY;
                    end else if (coin_present) begin
                        coins_accumulated <= sum_next;
                        if (sum_next >= {3'd0, item_price}) begin
                            dispense_item <= 1'b1;
                            change_amount <= (sum_next - {3'd0, item_price});
                            state         <= DISPENSING_ITEM;
                        end
                    end
                end

                // ---------------------------------------------------------
                DISPENSING_ITEM: begin
                    // dispense_item was pulsed on the entry cycle; it is low now
                    if (change_amount != 5'd0) begin
                        return_change <= 1'b1;
                        state         <= RETURN_CHANGE;
                    end else begin
                        state <= IDLE;
                    end
                end

                // ---------------------------------------------------------
                RETURN_CHANGE: begin
                    // return_change was asserted on entry; transaction complete
                    state <= IDLE;
                end

                // ---------------------------------------------------------
                RETURN_MONEY: begin
                    // error / return_money were asserted on entry; complete
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
