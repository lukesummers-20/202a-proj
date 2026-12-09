module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);
    // combinational priority encoder
    always_comb begin
        // default values
        idx   = 3'd0;
        valid = 1'b0;

        casez (req)
            8'b1xxxxxxx : begin idx = 3'd7; valid = 1'b1; end
            8'b01xxxxxx : begin idx = 3'd6; valid = 1'b1; end
            8'b001xxxxx : begin idx = 3'd5; valid = 1'b1; end
            8'b0001xxxx : begin idx = 3'd4; valid = 1'b1; end
            8'b00001xxx : begin idx = 3'd3; valid = 1'b1; end
            8'b000001xx : begin idx = 3'd2; valid = 1'b1; end
            8'b0000001x : begin idx = 3'd1; valid = 1'b1; end
            8'b00000001 : begin idx = 3'd0; valid = 1'b1; end
            default     : begin idx = 3'd0; valid = 1'b0; end
        endcase
    end
endmodule
