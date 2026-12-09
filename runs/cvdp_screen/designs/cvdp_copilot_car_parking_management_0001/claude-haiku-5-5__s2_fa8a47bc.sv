module car_parking_system #(
    parameter TOTAL_SPACES = 12
)(
    input  wire                          clk,
    input  wire                          reset,
    input  wire                          vehicle_entry_sensor,
    input  wire                          vehicle_exit_sensor,
    output reg  [((TOTAL_SPACES > 1) ? $clog2(TOTAL_SPACES) : 1)-1:0] available_spaces,
    output reg  [((TOTAL_SPACES > 1) ? $clog2(TOTAL_SPACES) : 1)-1:0] count_car,
    output wire                          led_status,
    output wire [6:0]                    seven_seg_display_available_tens,
    output wire [6:0]                    seven_seg_display_available_units,
    output wire [6:0]                    seven_seg_display_count_tens,
    output wire [6:0]                    seven_seg_display_count_units
);

    localparam W = (TOTAL_SPACES > 1) ? $clog2(TOTAL_SPACES) : 1;

    // FSM states
    localparam [1:0] S_IDLE  = 2'd0,
                     S_ENTRY = 2'd1,
                     S_EXIT  = 2'd2,
                     S_FULL  = 2'd3;

    reg [1:0] state;
    reg [1:0] next_state;

    // Combinational next-state logic
    always @(*) begin
        if (vehicle_entry_sensor && !vehicle_exit_sensor) begin
            if (available_spaces == 0)
                next_state = S_FULL;      // parking full: entry denied
            else
                next_state = S_ENTRY;
        end
        else if (vehicle_exit_sensor && !vehicle_entry_sensor) begin
            if (count_car == 0)
                next_state = S_IDLE;      // nothing to exit
            else
                next_state = S_EXIT;
        end
        else if (vehicle_entry_sensor && vehicle_exit_sensor) begin
            next_state = S_IDLE;          // simultaneous events: no net change
        end
        else begin
            if (available_spaces == 0)
                next_state = S_FULL;
            else
                next_state = S_IDLE;
        end
    end

    // State register and counter updates (asynchronous active-high reset)
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state            <= S_IDLE;
            available_spaces <= TOTAL_SPACES[W-1:0];
            count_car        <= {W{1'b0}};
        end
        else begin
            state <= next_state;
            case (next_state)
                S_ENTRY: begin
                    available_spaces <= available_spaces - 1'b1;
                    count_car        <= count_car + 1'b1;
                end
                S_EXIT: begin
                    available_spaces <= available_spaces + 1'b1;
                    count_car        <= count_car - 1'b1;
                end
                default: begin
                    available_spaces <= available_spaces;
                    count_car        <= count_car;
                end
            endcase
        end
    end

    // LED: 1 = parking available, 0 = parking full
    assign led_status = (available_spaces != 0);

    // Segment encoding function: bit6 = segment A ... bit0 = segment G
    function [6:0] seg_encode;
        input [3:0] digit;
        begin
            case (digit)
                4'd0: seg_encode = 7'b1111110;
                4'd1: seg_encode = 7'b0110000;
                4'd2: seg_encode = 7'b1101101;
                4'd3: seg_encode = 7'b1111001;
                4'd4: seg_encode = 7'b0110011;
                4'd5: seg_encode = 7'b1011011;
                4'd6: seg_encode = 7'b1011111;
                4'd7: seg_encode = 7'b1110000;
                4'd8: seg_encode = 7'b1111111;
                4'd9: seg_encode = 7'b1111011;
                default: seg_encode = 7'b0000000;
            endcase
        end
    endfunction

    // Split values into tens and units digits
    wire [7:0] avail_ext = {{(8-W){1'b0}}, available_spaces};
    wire [7:0] count_ext = {{(8-W){1'b0}}, count_car};

    wire [7:0] avail_tens  = avail_ext / 8'd10;
    wire [7:0] avail_units = avail_ext % 8'd10;
    wire [7:0] count_tens  = count_ext / 8'd10;
    wire [7:0] count_units = count_ext % 8'd10;

    assign seven_seg_display_available_tens  = seg_encode(avail_tens[3:0]);
    assign seven_seg_display_available_units = seg_encode(avail_units[3:0]);
    assign seven_seg_display_count_tens      = seg_encode(count_tens[3:0]);
    assign seven_seg_display_count_units     = seg_encode(count_units[3:0]);

endmodule
