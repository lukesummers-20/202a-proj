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

    state_t      state;
    logic [5:0]  accumulated;     // coins_accumulated
    logic [5:0]  change_calc;     // internal change value
    logic [2:0]  selected_id;     // latched item selection
    logic        prev_item_button;
    logic        prev_cancel;

    // Rising-edge detection for toggle-style inputs
    wire item_rise   = item_button & ~prev_item_button;
    wire cancel_rise = cancel      & ~prev_cancel;

    // Coin and item validation
    wire coin_present = (coin_input != 4'd0);
    wire coin_valid   = (coin_input == 4'd1) || (coin_input == 4'd2) ||
                        (coin_input == 4'd5) || (coin_input == 4'd10);
    wire item_valid   = (item_selected >= 3'd1) && (item_selected <= 3'd4);
    wire [5:0] new_total = accumulated + {2'b00, coin_input};
    wire accum_nonzero   = (accumulated != 6'd0);

    // Price table: item 1..4 -> 5, 10, 15, 20 units
    function automatic logic [4:0] get_price(input logic [2:0] id);
        case (id)
            3'd1:    get_price = 5'd5;
            3'd2:    get_price = 5'd10;
            3'd3:    get_price = 5'd15;
            3'd4:    get_price = 5'd20;
            default: get_price = 5'd0;
        endcase
    endfunction

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state            <= IDLE;
            accumulated      <= '0;
            change_calc      <= '0;
            selected_id      <= '0;
            prev_item_button <= 1'b0;
            prev_cancel      <= 1'b0;
            dispense_item    <= 1'b0;
            return_change    <= 1'b0;
            item_price       <= '0;
            change_amount    <= '0;
            dispense_item_id <= '0;
            error            <= 1'b0;
            return_money    <= 1'b0;
        end else begin
            prev_item_button <= item_button;
            prev_cancel      <= cancel;

            // One-cycle pulse defaults
            dispense_item    <= 1'b0;
            return_change    <= 1'b0;
            error            <= 1'b0;
            return_money     <= 1'b0;
            dispense_item_id <= '0;

            case (state)
                IDLE: begin
                    if (item_rise) begin
                        state <= ITEM_SELECTION;
                    end else if (coin_present) begin
                        // Coins inserted without item selection
                        error        <= 1'b1;
                        return_money <= accum_nonzero;
                        state        <= RETURN_MONEY;
                    end
                end

                ITEM_SELECTION: begin
                    if (cancel_rise || coin_present) begin
                        error        <= 1'b1;
                        return_money <= accum_nonzero;
                        state        <= RETURN_MONEY;
                    end else if (item_selected == 3'd0) begin
                        // No selection yet: keep waiting
                        state <= ITEM_SELECTION;
                    end else if (item_valid) begin
                        item_price  <= get_price(item_selected);
                        selected_id <= item_selected;
                        state       <= PAYMENT_VALIDATION;
                    end else begin
                        // Invalid item ID (no defined price)
                        error        <= 1'b1;
                        return_money <= accum_nonzero;
                        state        <= RETURN_MONEY;
                    end
                end

                PAYMENT_VALIDATION: begin
                    if (cancel_rise) begin
                        error        <= 1'b1;
                        return_money <= accum_nonzero;
                        state        <= RETURN_MONEY;
                    end else if (coin_present) begin
                        if (!coin_valid) begin
                            // Invalid coin: error and refund in the same transaction
                            error        <= 1'b1;
                            return_money <= accum_nonzero;
                            accumulated  <= '0;
                            item_price   <= '0;
                            selected_id  <= '0;
                            change_calc  <= '0;
                            state        <= IDLE;
                        end else begin
                            accumulated <= new_total;
                            if (new_total >= {1'b0, item_price}) begin
                                dispense_item <= 1'b1;
                                change_calc   <= new_total - {1'b0, item_price};
                                state         <= DISPENSING_ITEM;
                            end
                        end
                    end
                end

                DISPENSING_ITEM: begin
                    // dispense_item_id is driven for the dispensing cycle
                    dispense_item_id <= selected_id;
                    if (change_calc != 6'd0) begin
                        return_change <= 1'b1;
                        change_amount <= change_calc[4:0];
                        state         <= RETURN_CHANGE;
                    end else begin
                        accumulated <= '0;
                        item_price  <= '0;
                        selected_id <= '0;
                        change_calc <= '0;
                        state       <= IDLE;
                    end
                end

                RETURN_CHANGE: begin
                    accumulated  <= '0;
                    item_price   <= '0;
                    selected_id  <= '0;
                    change_calc  <= '0;
                    change_amount <= '0;
                    state        <= IDLE;
                end

                RETURN_MONEY: begin
                    accumulated  <= '0;
                    item_price   <= '0;
                    selected_id  <= '0;
                    change_calc  <= '0;
                    change_amount <= '0;
                    state        <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
