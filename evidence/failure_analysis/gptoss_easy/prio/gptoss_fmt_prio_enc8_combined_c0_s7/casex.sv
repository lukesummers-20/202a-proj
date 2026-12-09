module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);

    // Internal combinational signals
    logic [2:0] idx_int;
    logic       valid_int;

    // Combinational priority encoder
    always_comb begin
        // Valid is true if any request bit is high
        valid_int = |req;

        // Default index when no request is asserted
        idx_int = 3'd0;

        // Priority encoding: highest‑numbered 1 wins
        unique casex (req)
            8'b1xxxxxxx: idx_int = 3'd7;
            8'b01xxxxxx: idx_int = 3'd6;
            8'b001xxxxx: idx_int = 3'd5;
            8'b0001xxxx: idx_int = 3'd4;
            8'b00001xxx: idx_int = 3'd3;
            8'b000001xx: idx_int = 3'd2;
            8'b0000001x: idx_int = 3'd1;
            8'b00000001: idx_int = 3'd0;
            default:     idx_int = 3'd0; // when req == 0
        endcase
    end

    // Drive outputs
    assign idx   = idx_int;
    assign valid = valid_int;

endmodule
