module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoder
    always_comb begin
        // Default values
        valid = |req;        // valid asserted when any request is high
        idx   = 3'd0;        // default index

        // Highest‑priority detection (bit 7 highest)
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
        // If no bits are set, idx stays 0 and valid is 0
    end

endmodule
