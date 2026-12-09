module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoder
    always_comb begin
        // valid is high when any request is asserted
        valid = |req;

        if (!valid) begin
            idx = 3'd0;               // when no request, idx forced to 0
        end else begin
            // Find the highest‑numbered (most‑significant) 1 bit
            casex (req)
                8'b1xxxxxxx : idx = 3'd7;
                8'b01xxxxxx : idx = 3'd6;
                8'b001xxxxx : idx = 3'd5;
                8'b0001xxxx : idx = 3'd4;
                8'b00001xxx : idx = 3'd3;
                8'b000001xx : idx = 3'd2;
                8'b0000001x : idx = 3'd1;
                8'b00000001 : idx = 3'd0;
                default     : idx = 3'd0; // should never hit due to valid check
            endcase
        end
    end

endmodule
