module car_parking_system #(
    parameter TOTAL_SPACES = 12
)(
    input  logic                         clk,
    input  logic                         reset,            // active-high asynchronous reset
    input  logic                         vehicle_entry_sensor,
    input  logic                         vehicle_exit_sensor,

    output logic [((TOTAL_SPACES>1)?$clog2(TOTAL_SPACES):1)-1:0] available_spaces,
    output logic [((TOTAL_SPACES>1)?$clog2(TOTAL_SPACES):1)-1:0] count_car,
    output logic                         led_status,       // 1 = space available, 0 = full

    output logic [6:0]                   seven_seg_display_available_tens,
    output logic [6:0]                   seven_seg_display_available_units,
    output logic [6:0]                   seven_seg_display_count_tens,
    output logic [6:0]                   seven_seg_display_count_units
);

    localparam int W = (TOTAL_SPACES > 1) ? $clog2(TOTAL_SPACES) : 1;

    typedef enum logic [1:0] {
        IDLE     = 2'd0,
        ENTRY_P  = 2'd1,
        EXIT_P   = 2'd2,
        FULL     = 2'd3
    } state_t;

    state_t state;

    logic entry_ok;
    logic exit_ok;
    logic [W-1:0] next_avail;
    logic [W-1:0] next_cars;
    state_t next_state;

    // Valid operations: entry only when space exists and no simultaneous exit,
    // exit only when a car is present and no simultaneous entry.
    assign entry_ok = vehicle_entry_sensor && !vehicle_exit_sensor && (available_spaces != '0);
    assign exit_ok  = vehicle_exit_sensor  && !vehicle_entry_sensor && (count_car != '0);

    always_comb begin
        next_avail = available_spaces;
        next_cars  = count_car;
        if (entry_ok) begin
            next_avail = available_spaces - 1'b1;
            next_cars  = count_car + 1'b1;
        end else if (exit_ok) begin
            next_avail = available_spaces + 1'b1;
            next_cars  = count_car - 1'b1;
        end

        if (next_avail == '0)
            next_state = FULL;
        else if (entry_ok)
            next_state = ENTRY_P;
        else if (exit_ok)
            next_state = EXIT_P;
        else
            next_state = IDLE;
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            available_spaces <= W'(TOTAL_SPACES);
            count_car        <= '0;
            state            <= IDLE;
        end else begin
            available_spaces <= next_avail;
            count_car        <= next_cars;
            state            <= next_state;
        end
    end

    assign led_status = (available_spaces != '0);

    // 7-segment encoding: bit6 = segment A (MSB), bit0 = segment G (LSB); active high
    function automatic logic [6:0] seg7(input logic [3:0] d);
        case (d)
            4'd0: seg7 = 7'b1111110;
            4'd1: seg7 = 7'b0110000;
            4'd2: seg7 = 7'b1101101;
            4'd3: seg7 = 7'b1111001;
            4'd4: seg7 = 7'b0110011;
            4'd5: seg7 = 7'b1011011;
            4'd6: seg7 = 7'b1011111;
            4'd7: seg7 = 7'b1110000;
            4'd8: seg7 = 7'b1111111;
            4'd9: seg7 = 7'b1111011;
            default: seg7 = 7'b0000000;
        endcase
    endfunction

    logic [6:0]  avail_val;
    logic [6:0]  cars_val;
    integer      avail_int;
    integer      cars_int;

    always_comb begin
        avail_int = available_spaces;
        cars_int  = count_car;
        avail_val = 7'd0;
        cars_val  = 7'd0;
        avail_val = avail_int;
        cars_val  = cars_int;
    end

    always_comb begin
        seven_seg_display_available_tens  = seg7(4'(avail_int / 10));
        seven_seg_display_available_units = seg7(4'(avail_int % 10));
        seven_seg_display_count_tens      = seg7(4'(cars_int / 10));
        seven_seg_display_count_units     = seg7(4'(cars_int % 10));
    end

endmodule
