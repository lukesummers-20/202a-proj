module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoder
    always_comb begin
        // Default values when no request is present
        idx   = 3'd0;
        valid = 1'b0;

        if (req != 8'b0) begin
            valid = 1'b1;
            unique casez (req)
                8'b1???????: idx = 3'd7; // bit 7 set
                8'b01??????: idx = 3'd6; // bit 6 set
                8'b001?????: idx = 3'd5; // bit 5 set
                8'b0001????: idx = 3'd4; // bit 4 set
                8'b00001???: idx = 3'd3; // bit 3 set
                8'b000001??: idx = 3'd2; // bit 2 set
                8'b0000001?: idx = 3'd1; // bit 1 set
                8'b00000001: idx = 3'd0; // bit 0 set
                default:    idx = 3'd0; // should never occur
            endcase
        end
    end

endmodule
