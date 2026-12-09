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

    // Terminal-count conditions
    logic sec_wrap;   // ls_sec==9 && ms_sec==5  (59 seconds)
    logic min_wrap;   // sec_wrap && ls_min==9 && ms_min==5 (59 minutes)
    logic day_wrap;   // min_wrap && ms_hr==2 && ls_hr==3  (23 hours)

    assign sec_wrap = (ls_sec == 4'd9) && (ms_sec == 4'd5);
    assign min_wrap = sec_wrap && (ls_min == 4'd9) && (ms_min == 4'd5);
    assign day_wrap = min_wrap && (ms_hr == 4'd2) && (ls_hr == 4'd3);

    always_ff @(posedge clk) begin
        if (rst) begin
            ms_hr  <= 4'd0;
            ls_hr  <= 4'd0;
            ms_min <= 4'd0;
            ls_min <= 4'd0;
            ms_sec <= 4'd0;
            ls_sec <= 4'd0;
        end else begin
            // Seconds (units digit 0-9, tens digit 0-5)
            if (ls_sec == 4'd9) begin
                ls_sec <= 4'd0;
                if (ms_sec == 4'd5)
                    ms_sec <= 4'd0;
                else
                    ms_sec <= ms_sec + 4'd1;
            end else begin
                ls_sec <= ls_sec + 4'd1;
            end

            // Minutes: advance on seconds rollover (59 -> 00)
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

            // Hours: advance on minutes rollover (59 -> 00), wrap 23 -> 00
            if (min_wrap) begin
                if (ms_hr == 4'd2 && ls_hr == 4'd3) begin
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
