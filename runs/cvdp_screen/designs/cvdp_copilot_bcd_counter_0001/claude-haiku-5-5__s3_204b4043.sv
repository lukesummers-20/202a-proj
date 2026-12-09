module bcd_counter (
    input  logic       clk,
    input  logic       rst,
    output logic [3:0] ms_hr,
    output logic [3:0] ls_hr,
    output logic [3:0] ms_min,
    output logic [3:0] ls_min,
    output logic [3:0] ms_sec,
    output logic [3:0] ls_sec
);

    // Rollover conditions
    logic sec_roll;   // ls_sec == 9 and ms_sec == 5 -> seconds rolling over to 00
    logic min_roll;   // minute rollover (59:59 reached)
    logic hr_roll;    // 23:59:59 reached -> wrap to 00:00:00

    assign sec_roll = (ms_sec == 4'd5) && (ls_sec == 4'd9);
    assign min_roll = sec_roll && (ms_min == 4'd5) && (ls_min == 4'd9);
    assign hr_roll  = min_roll && (ms_hr == 4'd2) && (ls_hr == 4'd3);

    always_ff @(posedge clk) begin
        if (rst) begin
            ms_hr  <= 4'd0;
            ls_hr  <= 4'd0;
            ms_min <= 4'd0;
            ls_min <= 4'd0;
            ms_sec <= 4'd0;
            ls_sec <= 4'd0;
        end else begin
            // Seconds units digit: 0..9
            if (ls_sec == 4'd9)
                ls_sec <= 4'd0;
            else
                ls_sec <= ls_sec + 4'd1;

            // Seconds tens digit: 0..5
            if (ls_sec == 4'd9) begin
                if (ms_sec == 4'd5)
                    ms_sec <= 4'd0;
                else
                    ms_sec <= ms_sec + 4'd1;
            end

            // Minutes units digit: 0..9, increments on seconds rollover
            if (sec_roll) begin
                if (ls_min == 4'd9)
                    ls_min <= 4'd0;
                else
                    ls_min <= ls_min + 4'd1;
            end

            // Minutes tens digit: 0..5, increments on units rollover
            if (sec_roll && (ls_min == 4'd9)) begin
                if (ms_min == 4'd5)
                    ms_min <= 4'd0;
                else
                    ms_min <= ms_min + 4'd1;
            end

            // Hours: 00..23, increments on minute rollover
            if (min_roll) begin
                if (hr_roll) begin
                    ms_hr <= 4'd0;
                    ls_hr <= 4'd0;
                end else if (ls_hr == 4'd9) begin
                    ls_hr <= 4'd0;
                    ms_hr <= ms_hr + 4'd1;
                end else begin
                    ls_hr <= ls_hr + 4'd1;
                end
            end
        end
    end

endmodule
