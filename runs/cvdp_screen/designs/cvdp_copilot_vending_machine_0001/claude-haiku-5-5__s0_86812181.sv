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
    logic        item_btn_q;
    logic        cancel_q;
    logic [4:0]  acc;          // coins_accumulated
    logic [4:0]  change_calc;  // change computed at dispense time
    logic [2:0]  sel_id;       // currently selected item

    // Edge detection for toggle-type inputs
    wire item_btn_rise = item_button & ~item_btn_q;
    wire cancel_rise   = cancel      & ~cancel_q;

    // Coin presence: coin_input == 0 means no coin presented
    wire coin_present  = (coin_input != 4'd0);
    wire coin_valid    = (coin_input == 4'd1) || (coin_input == 4'd2) ||
                         (coin_input == 4'd5) || (coin_input == 4'd10);

    // Item validity (3'b001 .. 3'b100)
    wire item_valid    = (item_selected >= 3'd1) && (item_selected <= 3'd4);

    // Item price table (price units)
    function automatic logic [4:0] price_of(input logic [2:0] id);
        case (id)
            3'b001:  price_of = 5'd4;
            3'b010:  price_of = 5'd5;
            3'b011:  price_of = 5'd8;
            3'b100:  price_of = 5'd10;
            default: price_of = 5'd0;
        endcase
    endfunction

    // Error entry: raise error, return accumulated money, go to RETURN_MONEY
    task automatic enter_error();
        error        <= 1'b1;
        return_money <= (acc != 5'd0);
        state        <= RETURN_MONEY;
    endtask

    // Clear all transaction state
    task automatic clear_transaction();
        acc            <= 5'd0;
        change_calc    <= 5'd0;
        sel_id         <= 3'd0;
        item_price     <= 5'd0;
        state          <= IDLE;
    endtask

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state           <= IDLE;
            item_btn_q      <= 1'b0;
            cancel_q        <= 1'b0;
            acc             <= 5'd0;
            change_calc     <= 5'd0;
            sel_id          <= 3'd0;
            dispense_item   <= 1'b0;
            return_change   <= 1'b0;
            item_price      <= 5'd0;
            change_amount   <= 5'd0;
            dispense_item_id<= 3'd0;
            error           <= 1'b0;
            return_money    <= 1'b0;
        end
        else begin
            item_btn_q <= item_button;
            cancel_q   <= cancel;

            // One-cycle pulse outputs default to low every cycle
            dispense_item    <= 1'b0;
            return_change    <= 1'b0;
            change_amount    <= 5'd0;
            dispense_item_id <= 3'd0;
            error            <= 1'b0;
            return_money     <= 1'b0;

            case (state)
                // ----------------------------------------------------------
                IDLE: begin
                    if (item_btn_rise) begin
                        state <= ITEM_SELECTION;
                    end
                    else if (coin_present) begin
                        // Coin inserted without item selection
                        enter_error();
                    end
                end

                // ----------------------------------------------------------
                ITEM_SELECTION: begin
                    if (cancel_rise) begin
                        enter_error();
                    end
                    else if (coin_present) begin
                        // Coins before item selection is an error
                        enter_error();
                    end
                    else if (item_selected == 3'd0) begin
                        // No selection made yet: keep waiting
                        state <= ITEM_SELECTION;
                    end
                    else if (item_valid) begin
                        sel_id     <= item_selected;
                        item_price <= price_of(item_selected);
                        state      <= PAYMENT_VALIDATION;
                    end
                    else begin
                        // Invalid item ID (no defined price)
                        enter_error();
                    end
                end

                // ----------------------------------------------------------
                PAYMENT_VALIDATION: begin
                    if (cancel_rise) begin
                        enter_error();
                    end
                    else if (coin_present) begin
                        if (!coin_valid) begin
                            enter_error();
                        end
                        else begin
                            // Accumulated value never exceeds price + 10 (< 32)
                            logic [4:0] new_acc;
                            new_acc = acc + coin_input[4:0];
                            if (new_acc >= item_price) begin
                                acc              <= new_acc;
                                dispense_item    <= 1'b1;
                                dispense_item_id <= sel_id;
                                change_calc      <= new_acc - item_price;
                                state            <= DISPENSING_ITEM;
                            end
                            else begin
                                acc <= new_acc;
                            end
                        end
                    end
                end

                // ----------------------------------------------------------
                DISPENSING_ITEM: begin
                    // dispense_item was pulsed on entry; it is low now
                    if (change_calc != 5'd0) begin
                        return_change <= 1'b1;
                        change_amount <= change_calc;
                        state         <= RETURN_CHANGE;
                    end
                    else begin
                        clear_transaction();
                    end
                end

                // ----------------------------------------------------------
                RETURN_CHANGE: begin
                    // return_change/change_amount were pulsed on entry
                    clear_transaction();
                end

                // ----------------------------------------------------------
                RETURN_MONEY: begin
                    // return_money (if any) and error were pulsed on entry
                    clear_transaction();
                end

                default: begin
                    clear_transaction();
                end
            endcase
        end
    end

endmodule
