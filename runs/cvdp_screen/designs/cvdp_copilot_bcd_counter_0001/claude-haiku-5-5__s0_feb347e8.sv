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

    // Hour roll-over condition: 23
    logic hour_end;
    assign hour_end = (ms_hr == 4'd2) && (ls_hr == 4'd3);

    always_ff @(posedge clk) begin
        if (rst) begin
            ms_hr  <= 4'd0;
            ls_hr  <= 4'd0;
            ms_min <= 4'd0;
            ls_min <= 4'd0;
            ms_sec <= 4'd0;
            ls_sec <= 4'd0;
        end else begin
            // Seconds
            if (ls_sec == 4'd9) begin
                ls_sec <= 4'd0;
                if (ms_sec == 4'd5) begin
                    ms_sec <= 4'd0;
                    // Minutes
                    if (ls_min == 4'd9) begin
                        ls_min <= 4'd0;
                        if (ms_min == 4'd5) begin
                            ms_min <= 4'd0;
                            // Hours (24-hour format, wraps after 23)
                            if (hour_end) begin
                                ms_hr <= 4'd0;
                                ls_hr <= 4'd0;
                            end else if (ls_hr == 4'd9) begin
                                ls_hr <= 4'd0;
                                ms_hr <= ms_hr + 4'd1;
                            end else begin
                                ls_hr <= ls_hr + 4'd1;
                            end
                        end else begin
                            ms_min <= ms_min + 4'd1;
                        end
                    end else begin
                        ls_min <= ls_min + 4'd1;
                    end
                end else begin
                    ms_sec <= ms_sec + 4'd1;
                end
            end else begin
                ls_sec <= ls_sec + 4'd1;
            end
        end
    end

endmodule
