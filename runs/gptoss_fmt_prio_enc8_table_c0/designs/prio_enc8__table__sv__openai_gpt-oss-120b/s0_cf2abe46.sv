module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest‑priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);
    // Combinational priority encoder
    always_comb begin
        // valid is true if any request line is asserted
        valid = |req;

        // Determine the index of the highest‑priority asserted request
        casez (req)
            8'b1???????: idx = 3'd7; // req[7] asserted
            8'b01??????: idx = 3'd6; // req[6] asserted
            8'b001?????: idx = 3'd5; // req[5] asserted
            8'b0001????: idx = 3'd4; // req[4] asserted
            8'b00001???: idx = 3'd3; // req[3] asserted
            8'b000001??: idx = 3'd2; // req[2] asserted
            8'b0000001?: idx = 3'd1; // req[1] asserted
            8'b00000001: idx = 3'd0; // req[0] asserted
            default:     idx = 3'd0; // no request asserted
        endcase
    end
endmodule
