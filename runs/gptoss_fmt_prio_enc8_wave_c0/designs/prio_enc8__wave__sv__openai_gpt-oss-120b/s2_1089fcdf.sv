module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // combinational logic for priority encoding
    logic [2:0] idx_n;
    logic       valid_n;

    always_comb begin
        if (req == 8'b0) begin
            idx_n   = 3'd0;
            valid_n = 1'b0;
        end else begin
            valid_n = 1'b1;
            // highest‑numbered 1‑bit detection
            if      (req[7]) idx_n = 3'd7;
            else if (req[6]) idx_n = 3'd6;
            else if (req[5]) idx_n = 3'd5;
            else if (req[4]) idx_n = 3'd4;
            else if (req[3]) idx_n = 3'd3;
            else if (req[2]) idx_n = 3'd2;
            else if (req[1]) idx_n = 3'd1;
            else              idx_n = 3'd0; // req[0] must be 1 here
        end
    end

    // drive outputs
    assign idx   = idx_n;
    assign valid = valid_n;

endmodule
