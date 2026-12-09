module car_parking_system #(
    parameter TOTAL_SPACES = 12
)(
    input  logic                                clk,
    input  logic                                reset,
    input  logic                                vehicle_entry_sensor,
    input  logic                                vehicle_exit_sensor,
    output logic [$clog2(TOTAL_SPACES)-1:0]     available_spaces,
    output logic [$clog2(TOTAL_SPACES)-1:0]     count_car,
    output logic                                led_status,
    output logic [6:0]                          seven_seg_display_available_tens,
    output logic [6:0]                          seven_seg_display_available_units,
    output logic [6:0]                          seven_seg_display_count_tens,
    output logic [6:0]                          seven_seg_display_count_units
);

    localparam int W = $clog2(TOTAL_SPACES);

    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        ENTRY_S = 2'd1,
        EXIT_S  = 2'd2,
        FULL_S  = 2'd3
    } state_t;

    state_t state, state_n;

    logic [W-1:0] avail_n;
    logic [W-1:0] count_n;
    logic         entry_fire;
    logic         exit_fire;

    // Segment encoding: [6]=A ... [0]=G, active high
    function automatic logic [6:0] seg7(input logic [3:0] d);
        case (d)
            4'd0:    seg7 = 7'b1111110;
            4'd1:    seg7 = 7'b0110000;
            4'd2:    seg7 = 7'b1101101;
            4'd3:    seg7 = 7'b1111001;
            4'd4:    seg7 = 7'b0110011;
            4'd5:    seg7 = 7'b1011011;
            4'd6:    seg7 = 7'b1011111;
            4'd7:    seg7 = 7'b1110000;
            4'd8:    seg7 = 7'b1111111;
            4'd9:    seg7 = 7'b1111011;
            default: seg7 = 7'b0000000;
        endcase
    endfunction

    // Combinational next-state / next-count logic
    always_comb begin
        entry_fire = vehicle_entry_sensor && (available_spaces != '0);
        exit_fire  = vehicle_exit_sensor  && (count_car != '0);

        if (entry_fire && !exit_fire) begin
            avail_n = available_spaces - 1'b1;
            count_n = count_car + 1'b1;
        end else if (exit_fire && !entry_fire) begin
            avail_n = available_spaces + 1'b1;
            count_n = count_car - 1'b1;
        end else begin
            avail_n = available_spaces;
            count_n = count_car;
        end

        if (entry_fire && !exit_fire)
            state_n = ENTRY_S;
        else if (exit_fire && !entry_fire)
            state_n = EXIT_S;
        else if (avail_n == '0)
            state_n = FULL_S;
        else
            state_n = IDLE;
    end

    // Sequential logic with asynchronous reset
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            available_spaces <= W'(TOTAL_SPACES);
            count_car        <= '0;
            state            <= IDLE;
        end else begin
            available_spaces <= avail_n;
            count_car        <= count_n;
            state            <= state_n;
        end
    end

    // Status LED: 1 = spaces available, 0 = full
    assign led_status = (available_spaces != '0);

    // 7-segment display drivers (2-digit decimal)
    logic [7:0] avail_val;
    logic [7:0] count_val;

    always_comb begin
        avail_val = 8'(available_spaces);
        count_val = 8'(count_car);
    end

    assign seven_seg_display_available_tens  = seg7(4'(avail_val / 8'd10));
    assign seven_seg_display_available_units = seg7(4'(avail_val % 8'd10));
    assign seven_seg_display_count_tens      = seg7(4'(count_val / 8'd10));
    assign seven_seg_display_count_units     = seg7(4'(count_val % 8'd10));

endmodule
