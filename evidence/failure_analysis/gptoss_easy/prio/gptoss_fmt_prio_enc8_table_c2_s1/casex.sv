module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Combinational priority encoder
    logic [2:0] idx_next;
    logic       valid_next;

    always_comb begin
        valid_next = |req;               // any request asserted?

        casex (req)
            8'b1xxxxxxx: idx_next = 3'd7;
            8'b01xxxxxx: idx_next = 3'd6;
            8'b001xxxxx: idx_next = 3'd5;
            8'b0001xxxx: idx_next = 3'd4;
            8'b00001xxx: idx_next = 3'd3;
            8'b000001xx: idx_next = 3'd2;
            8'b0000001x: idx_next = 3'd1;
            8'b00000001: idx_next = 3'd0;
            default:     idx_next = 3'd0; // when no request, idx is don't‑care; drive zero
        endcase
    end

    assign idx   = idx_next;
    assign valid = valid_next;

endmodule
