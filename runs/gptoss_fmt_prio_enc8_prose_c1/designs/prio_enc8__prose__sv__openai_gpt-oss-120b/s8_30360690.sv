module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Purely combinational priority encoder
    always_comb begin
        // Default values when no request is asserted
        valid = 1'b0;
        idx   = 3'd0;

        // Check from highest priority (bit 7) down to lowest (bit 0)
        if (req[7]) begin
            valid = 1'b1;
            idx   = 3'd7;
        end
        else if (req[6]) begin
            valid = 1'b1;
            idx   = 3'd6;
        end
        else if (req[5]) begin
            valid = 1'b1;
            idx   = 3'd5;
        end
        else if (req[4]) begin
            valid = 1'b1;
            idx   = 3'd4;
        end
        else if (req[3]) begin
            valid = 1'b1;
            idx   = 3'd3;
        end
        else if (req[2]) begin
            valid = 1'b1;
            idx   = 3'd2;
        end
        else if (req[1]) begin
            valid = 1'b1;
            idx   = 3'd1;
        end
        else if (req[0]) begin
            valid = 1'b1;
            idx   = 3'd0;
        end
    end

endmodule
