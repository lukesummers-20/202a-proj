module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);
    // internal combinational signals
    logic [2:0] idx_i;
    logic       valid_i;

    // combinational priority encoder
    always_comb begin
        if (req == 8'b0) begin
            idx_i   = 3'd0;
            valid_i = 1'b0;
        end else begin
            valid_i = 1'b1;
            casez (req)
                8'b1???????: idx_i = 3'd7;
                8'b01??????: idx_i = 3'd6;
                8'b001?????: idx_i = 3'd5;
                8'b0001????: idx_i = 3'd4;
                8'b00001???: idx_i = 3'd3;
                8'b000001??: idx_i = 3'd2;
                8'b0000001?: idx_i = 3'd1;
                8'b00000001: idx_i = 3'd0;
                default:    idx_i = 3'd0; // fallback (should not be reached)
            endcase
        end
    end

    // drive outputs
    assign idx   = idx_i;
    assign valid = valid_i;

endmodule
