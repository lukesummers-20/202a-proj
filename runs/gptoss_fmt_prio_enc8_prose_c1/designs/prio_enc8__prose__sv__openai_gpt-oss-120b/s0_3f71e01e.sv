module prio_enc8 (
    input  logic [7:0] req,    // interrupt request lines; bit 7 has the highest priority
    output logic [2:0] idx,    // index of the highest-priority asserted request
    output logic       valid   // 1 when at least one request is asserted
);
    // Purely combinational 8‑to‑3 priority encoder
    always_comb begin
        valid = |req;                // any request asserted?
        case (1'b1)
            req[7]: idx = 3'd7;
            req[6]: idx = 3'd6;
            req[5]: idx = 3'd5;
            req[4]: idx = 3'd4;
            req[3]: idx = 3'd3;
            req[2]: idx = 3'd2;
            req[1]: idx = 3'd1;
            req[0]: idx = 3'd0;
            default: idx = 3'd0;    // no request asserted
        endcase
    end
endmodule
