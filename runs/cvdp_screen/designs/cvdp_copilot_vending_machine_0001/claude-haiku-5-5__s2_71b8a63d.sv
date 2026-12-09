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

    // ------------------------------------------------------------------
    // State encoding
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        IDLE              = 3'd0,
        ITEM_SELECTION    = 3'd1,
        PAYMENT_VALIDATION= 3'd2,
        DISPENSING_ITEM   = 3'd3,
        RETURN_CHANGE     = 3'd4,
        RETURN_MONEY      = 3'd5
    } state_t;

    state_t state;

    // ------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------
    logic [5:0] coins_accumulated;
    logic [2:0] sel_id;
    logic       item_btn_d;
    logic       cancel_d;

    // ------------------------------------------------------------------
    // Item price table (items 3'b001 .. 3'b100)
    // ------------------------------------------------------------------
    function automatic logic [4:0] get_price(input logic [2:0] id);
        case (id)
            3'b001:  get_price = 5'd5;
            3'b010:  get_price = 5'd10;
            3'b011:  get_price = 5'd15;
            3'b100:  get_price = 5'd20;
            default: get_price = 5'd0;
        endcase
    endfunction

    function automatic logic valid_item(input logic [2:0] id);
        valid_item = (id >= 3'b001) && (id <= 3'b100);
    endfunction

    function automatic logic valid_coin(input logic [3:0] c);
        valid_coin = (c == 4'd1) || (c == 4'd2) || (c == 4'd5) || (c == 4'd10);
    endfunction

    // ------------------------------------------------------------------
    // Edge detection helpers (toggle inputs respond to rising edge only)
    // ------------------------------------------------------------------
    logic item_btn_rise;
    logic cancel_rise;
    logic coin_event;   // a non-zero coin_input value is presented

    assign item_btn_rise = item_button & ~item_btn_d;
    assign cancel_rise   = cancel      & ~cancel_d;
    assign coin_event    = (coin_input != 4'd0);

    // ------------------------------------------------------------------
    // Sequential FSM and output logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state              <= IDLE;
            coins_accumulated  <= '0;
            sel_id             <= '0;
            item_btn_d         <= 1'b0;
            cancel_d           <= 1'b0;
            dispense_item     <= 1'b0;
            return_change     <= 1'b0;
            item_price        <= '0;
            change_amount     <= '0;
            dispense_item_id  <= '0;
            error             <= 1'b0;
            return_money      <= 1'b0;
        end else begin
            // One-cycle pulse outputs default low every cycle
            dispense_item <= 1'b0;
            return_change <= 1'b0;
            error         <= 1'b0;
            return_money  <= 1'b0;

            // Edge detector history
            item_btn_d <= item_button;
            cancel_d   <= cancel;

            case (state)
                // ----------------------------------------------------------
                IDLE: begin
                    if (coin_event) begin
                        // Coin inserted without item selection
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (item_btn_rise) begin
                        change_amount    <= '0;
                        dispense_item_id <= '0;
                        state            <= ITEM_SELECTION;
                    end
                end

                // ----------------------------------------------------------
                ITEM_SELECTION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_event) begin
                        // Coins before item selection are not allowed
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (valid_item(item_selected)) begin
                        sel_id     <= item_selected;
                        item_price <= get_price(item_selected);
                        state      <= PAYMENT_VALIDATION;
                    end else if (item_selected != 3'b000) begin
                        // Invalid item ID (no price defined)
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end
                    // item_selected == 0 : no selection yet, keep waiting
                end

                // ----------------------------------------------------------
                PAYMENT_VALIDATION: begin
                    if (cancel_rise) begin
                        error <= 1'b1;
                        state <= RETURN_MONEY;
                    end else if (coin_event) begin
                        if (!valid_coin(coin_input)) begin
                            // Invalid coin: error, return all money, go idle
                            error        <= 1'b1;
                            return_money <= (coins_accumulated != 6'd0);
                            coins_accumulated <= '0;
                            item_price   <= '0;
                            state        <= IDLE;
                        end else begin
                            logic [5:0] sum;
                            sum = coins_accumulated + {2'b00, coin_input};
                            coins_accumulated <= sum;
                            if (sum >= {1'b0, item_price})
                                state <= DISPENSING_ITEM;
                        end
                    end
                end

                // ----------------------------------------------------------
                DISPENSING_ITEM: begin
                    dispense_item    <= 1'b1;
                    dispense_item_id <= sel_id;
                    if (coins_accumulated > {1'b0, item_price}) begin
                        change_amount <= 5'(coins_accumulated - {1'b0, item_price});
                        state         <= RETURN_CHANGE;
                    end else begin
                        coins_accumulated <= '0;
                        item_price        <= '0;
                        state             <= IDLE;
                    end
                end

                // ----------------------------------------------------------
                RETURN_CHANGE: begin
                    return_change     <= 1'b1;
                    coins_accumulated <= '0;
                    item_price        <= '0;
                    state             <= IDLE;
                end

                // ----------------------------------------------------------
                RETURN_MONEY: begin
                    if (coins_accumulated != 6'd0)
                        return_money <= 1'b1;
                    coins_accumulated <= '0;
                    item_price        <= '0;
                    state             <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
