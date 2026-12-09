module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoder
    always_comb begin
        // valid flag: any bit set?
        valid = |req;

        // default idx when no request
        idx = 3'd0;

        if (valid) begin
            // Determine highest‑numbered 1 bit (bit 7 has highest priority)
            unique casez (req)
                8'b1???????: idx = 3'd7;
                8'b01??????: idx = 3'd6;
                8'b001?????: idx = 3'd5;
                8'b0001????: idx = 3'd4;
                8'b00001???: idx = 3'd3;
                8'b000001??: idx = 3'd2;
                8'b0000001?: idx = 3'd1;
                8'b00000001: idx = 3'd0;
                default:     idx = 3'd0; // should never be reached
            endcase
        end
    end

endmodule
