module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);
    // combinational priority encoder
    always_comb begin : priority_encode
        idx   = 3'd0; // default when req == 0
        valid = 1'b0;
        for (int i = 7; i >= 0; i--) begin
            if (req[i]) begin
                idx   = i[2:0];
                valid = 1'b1;
                // highest‑numbered 1 bit found, exit loop
                break;
            end
        end
    end
endmodule
