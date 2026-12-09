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
    logic        item_button_q;
    logic        cancel_q;
    logic        item_btn_rise;
    logic        cancel_rise;
    logic [4:0]  coins_accumulated;
    logic [2:0]  selected_item;
    logic [5:0]  coin_sum;

    assign item_btn_rise = item_button & ~item_button_q;
    assign cancel_rise   = cancel & ~cancel_q;
    assign coin_sum      = {1'b0, coins_accumulated} + {2'b00, coin_input};

    // Item ID 3'b001..3'b100 map to defined prices
    function automatic logic valid_item(input logic [2:0] id);
        return (id >= 3'd1) && (id <= 3'd4);
    endfunction

    function automatic logic [4:0] price_of(input logic [2:0] id);
        case (id)
            3'd1:    return 5'd5;
            3'd2:    return 5'd10;
            3'd3:    return 5'd15;
            3'd4:    return 5'd20;
            default: return 5'd0;
        endcase
    endfunction

    function automatic logic valid_coin(input logic [3:0] c);
        return (c == 4'd1) || (c == 4'd2) || (c == 4'd5) || (c == 4'd10);
    endfunction

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state              <= IDLE;
            item_button_q      <= 1'b0;
            cancel_q           <= 1'b0;
            dispense_item      <= 1'b0;
            return_change      <= 1'b0;
            item_price         <= 5'd0;
            change_amount      <= 5'd0;
            dispense_item_id   <= 3'd0;
            error              <= 1'b0;
            return_money       <= 1'b0;
            coins_accumulated  <= 5'd0;
            selected_item      <= 3'd0;
        end else begin
            item_button_q <= item_button;
            cancel_q      <= cancel;

            // Single-cycle pulse outputs default low every cycle
            dispense_item <= 1'b0;
            return_change <= 1'b0;
            error         <= 1'b0;
            return_money  <= 1'b0;

            case (state)
                IDLE: begin
                    item_price        <= 5'd0;
                    change_amount     <= 5'd0;
                    dispense_item_id  <= 3'd0;
                    selected_item     <= 3'd0;
                    coins_accumulated <= 5'd0;
                    if (coin_input != 4'd0) begin
                        // Coins inserted without item selection
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (item_btn_rise) begin
                        state <= ITEM_SELECTION;
                    end
                end

                ITEM_SELECTION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_input != 4'd0) begin
                        // Coins before item selection is complete
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (item_selected == 3'd0) begin
                        // No selection yet; keep waiting
                        state <= ITEM_SELECTION;
                    end else if (valid_item(item_selected)) begin
                        item_price    <= price_of(item_selected);
                        selected_item <= item_selected;
                        state         <= PAYMENT_VALIDATION;
                    end else begin
                        // Invalid item ID
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end
                end

                PAYMENT_VALIDATION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_input == 4'd0) begin
                        // No coin presented this cycle
                        state <= PAYMENT_VALIDATION;
                    end else if (!valid_coin(coin_input)) begin
                        // Invalid coin value
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else begin
                        coins_accumulated <= coin_sum[4:0];
                        if (coin_sum >= {1'b0, item_price})
                            state <= DISPENSING_ITEM;
                        else
                            state <= PAYMENT_VALIDATION;
                    end
                end

                DISPENSING_ITEM: begin
                    dispense_item    <= 1'b1;
                    dispense_item_id <= selected_item;
                    coins_accumulated <= 5'd0;
                    if (coins_accumulated > item_price) begin
                        change_amount <= coins_accumulated - item_price;
                        state         <= RETURN_CHANGE;
                    end else begin
                        state <= IDLE;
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
                    state             <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
