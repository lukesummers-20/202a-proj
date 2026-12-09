module car_parking_system #(
    parameter TOTAL_SPACES = 12
)(
    input  wire                         clk,
    input  wire                         reset,
    input  wire                         vehicle_entry_sensor,
    input  wire                         vehicle_exit_sensor,
    output wire [$clog2(TOTAL_SPACES)-1:0] available_spaces,
    output wire [$clog2(TOTAL_SPACES)-1:0] count_car,
    output wire                         led_status,
    output wire [6:0]                   seven_seg_display_available_tens,
    output wire [6:0]                   seven_seg_display_available_units,
    output wire [6:0]                   seven_seg_display_count_tens,
    output wire [6:0]                   seven_seg_display_count_units
);

    localparam CW    = $clog2(TOTAL_SPACES);
    localparam CNT_W = $clog2(TOTAL_SPACES + 1);

    typedef enum logic [1:0] {
        IDLE  = 2'd0,
        ENTRY = 2'd1,
        EXIT  = 2'd2,
        FULL  = 2'd3
    } state_t;

    state_t             state, state_next;
    reg  [CNT_W-1:0]    cars;       // internal car counter
    reg  [CNT_W-1:0]    cars_next;

    wire entry_fire = vehicle_entry_sensor && (cars < TOTAL_SPACES);
    wire exit_fire  = vehicle_exit_sensor  && (cars > 0);

    // Next-count logic
    always @(*) begin
        cars_next = cars;
        if (entry_fire && !exit_fire)
            cars_next = cars + 1'b1;
        else if (exit_fire && !entry_fire)
            cars_next = cars - 1'b1;
    end

    // Next-state logic
    always @(*) begin
        if (cars_next == TOTAL_SPACES)
            state_next = FULL;
        else if (entry_fire && !exit_fire)
            state_next = ENTRY;
        else if (exit_fire && !entry_fire)
            state_next = EXIT;
        else
            state_next = IDLE;
    end

    // Sequential logic with asynchronous reset
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            cars  <= {CNT_W{1'b0}};
            state <= IDLE;
        end else begin
            cars  <= cars_next;
            state <= state_next;
        end
    end

    // Derived outputs
    wire [CNT_W-1:0] avail_int = TOTAL_SPACES - cars;

    assign count_car        = cars[CW-1:0];
    assign available_spaces = avail_int[CW-1:0];
    assign led_status       = (avail_int != 0);

    // Decimal digit split (values up to 99)
    wire [7:0] avail_ext = {{(8-CNT_W){1'b0}}, avail_int};
    wire [7:0] cars_ext  = {{(8-CNT_W){1'b0}}, cars};

    wire [3:0] avail_tens_d = avail_ext / 10;
    wire [3:0] avail_units_d = avail_ext % 10;
    wire [3:0] count_tens_d  = cars_ext / 10;
    wire [3:0] count_units_d = cars_ext % 10;

    // 7-segment encoder: bit6 = segment A (MSB), bit0 = segment G (LSB); active high
    function automatic [6:0] seg_encode(input [3:0] d);
        case (d)
            4'd0:    seg_encode = 7'b1111110;
            4'd1:    seg_encode = 7'b0110000;
            4'd2:    seg_encode = 7'b1101101;
            4'd3:    seg_encode = 7'b1111001;
            4'd4:    seg_encode = 7'b0110011;
            4'd5:    seg_encode = 7'b1011011;
            4'd6:    seg_encode = 7'b1011111;
            4'd7:    seg_encode = 7'b1110000;
            4'd8:    seg_encode = 7'b1111111;
            4'd9:    seg_encode = 7'b1111011;
            default: seg_encode = 7'b0000000;
        endcase
    endfunction

    assign seven_seg_display_available_tens  = seg_encode(avail_tens_d);
    assign seven_seg_display_available_units = seg_encode(avail_units_d);
    assign seven_seg_display_count_tens      = seg_encode(count_tens_d);
    assign seven_seg_display_count_units     = seg_encode(count_units_d);

endmodule
