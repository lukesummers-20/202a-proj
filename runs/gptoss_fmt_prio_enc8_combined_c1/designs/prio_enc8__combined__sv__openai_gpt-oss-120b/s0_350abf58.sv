module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoding
    always_comb begin
        // default values
        idx   = 3'd0;
        valid = |req;                     // any bit set?

        // priority from highest (7) to lowest (0)
        if (req[7]) begin
            idx = 3'd7;
        end
        else if (req[6]) begin
            idx = 3'd6;
        end
        else if (req[5]) begin
            idx = 3'd5;
        end
        else if (req[4]) begin
            idx = 3'd4;
        end
        else if (req[3]) begin
            idx = 3'd3;
        end
        else if (req[2]) begin
            idx = 3'd2;
        end
        else if (req[1]) begin
            idx = 3'd1;
        end
        else if (req[0]) begin
            idx = 3'd0;
        end
        else begin
            idx = 3'd0; // when no request, idx forced to 0
        end
    end

endmodule
