module car_parking_system #(
    parameter TOTAL_SPACES = 12
)(
    input  logic                              clk,
    input  logic                              reset,
    input  logic                              vehicle_entry_sensor,
    input  logic                              vehicle_exit_sensor,
    output logic [$clog2(TOTAL_SPACES+1)-1:0] available_spaces,
    output logic [$clog2(TOTAL_SPACES+1)-1:0] count_car,
    output logic                              led_status,
    output logic [6:0]                        seven_seg_display_available_tens,
    output logic [6:0]                        seven_seg_display_available_units,
    output logic [6:0]                        seven_seg_display_count_tens,
    output logic [6:0]                        seven_seg_display_count_units
);

    typedef enum logic [1:0] {
        IDLE      = 2'd0,
        ENTRY_P   = 2'd1,
        EXIT_P    = 2'd2,
        FULL_S    = 2'd3
    } state_t;

    state_t state;

    // Segment encoding: bit6 = A ... bit0 = G, active-high segments
    function automatic logic [6:0] seg_decode(input logic [3:0] d);
        case (d)
            4'd0:    seg_decode = 7'b1111110;
            4'd1:    seg_decode = 7'b0110000;
            4'd2:    seg_decode = 7'b1101101;
            4'd3:    seg_decode = 7'b1111001;
            4'd4:    seg_decode = 7'b0110011;
            4'd5:    seg_decode = 7'b1011011;
            4'd6:    seg_decode = 7'b1011111;
            4'd7:    seg_decode = 7'b1110000;
            4'd8:    seg_decode = 7'b1111111;
            4'd9:    seg_decode = 7'b1111011;
            default: seg_decode = 7'b0000000;
        endcase
    endfunction

    logic enter_ok;
    logic exit_ok;
    logic [$clog2(TOTAL_SPACES+1)-1:0] avail_next;
    logic [$clog2(TOTAL_SPACES+1)-1:0] count_next;

    always_comb begin
        enter_ok   = vehicle_entry_sensor && !vehicle_exit_sensor && (available_spaces != 0);
        exit_ok    = vehicle_exit_sensor && !vehicle_entry_sensor && (count_car != 0);
        avail_next = available_spaces;
        count_next = count_car;
        if (enter_ok) begin
            avail_next = available_spaces - 1'b1;
            count_next = count_car + 1'b1;
        end else if (exit_ok) begin
            avail_next = available_spaces + 1'b1;
            count_next = count_car - 1'b1;
        end
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            available_spaces <= TOTAL_SPACES;
            count_car        <= '0;
            state            <= IDLE;
        end else begin
            available_spaces <= avail_next;
            count_car        <= count_next;
            if (enter_ok)
                state <= ENTRY_P;
            else if (exit_ok)
                state <= EXIT_P;
            else if (avail_next == 0)
                state <= FULL_S;
            else
                state <= IDLE;
        end
    end

    // Status outputs
    always_comb begin
        led_status = (available_spaces != 0);
    end

    // 7-segment decoding (two digits each, supports values up to 99)
    logic [7:0] avail_val;
    logic [7:0] count_val;
    logic [3:0] avail_tens, avail_units;
    logic [3:0] count_tens, count_units;

    always_comb begin
        avail_val   = 8'(available_spaces);
        count_val   = 8'(count_car);
        avail_tens  = 4'(avail_val / 8'd10);
        avail_units = 4'(avail_val % 8'd10);
        count_tens  = 4'(count_val / 8'd10);
        count_units = 4'(count_val % 8'd10);
    end

    assign seven_seg_display_available_tens  = seg_decode(avail_tens);
    assign seven_seg_display_available_units = seg_decode(avail_units);
    assign seven_seg_display_count_tens      = seg_decode(count_tens);
    assign seven_seg_display_count_units     = seg_decode(count_units);

endmodule
