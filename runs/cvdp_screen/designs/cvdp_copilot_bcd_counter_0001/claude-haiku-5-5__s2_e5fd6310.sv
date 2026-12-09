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

    // Carry conditions
    logic sec_wrap;   // 59 seconds -> rollover
    logic min_wrap;   // 59:59 -> rollover
    logic hr_wrap;    // 23:59:59 -> 00:00:00

    assign sec_wrap = (ls_sec == 4'd9) && (ms_sec == 4'd5);
    assign min_wrap = sec_wrap && (ls_min == 4'd9) && (ms_min == 4'd5);
    assign hr_wrap  = min_wrap && (ms_hr == 4'd2) && (ls_hr == 4'd3);

    always_ff @(posedge clk) begin
        if (rst) begin
            ms_hr  <= 4'd0;
            ls_hr  <= 4'd0;
            ms_min <= 4'd0;
            ls_min <= 4'd0;
            ms_sec <= 4'd0;
            ls_sec <= 4'd0;
        end else begin
            // Seconds counter
            if (ls_sec == 4'd9) begin
                ls_sec <= 4'd0;
                if (ms_sec == 4'd5)
                    ms_sec <= 4'd0;
                else
                    ms_sec <= ms_sec + 4'd1;
            end else begin
                ls_sec <= ls_sec + 4'd1;
            end

            // Minutes counter (increments on seconds rollover)
            if (sec_wrap) begin
                if (ls_min == 4'd9) begin
                    ls_min <= 4'd0;
                    if (ms_min == 4'd5)
                        ms_min <= 4'd0;
                    else
                        ms_min <= ms_min + 4'd1;
                end else begin
                    ls_min <= ls_min + 4'd1;
                end
            end

            // Hours counter (24-hour format, increments on minutes rollover)
            if (min_wrap) begin
                if (hr_wrap) begin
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
