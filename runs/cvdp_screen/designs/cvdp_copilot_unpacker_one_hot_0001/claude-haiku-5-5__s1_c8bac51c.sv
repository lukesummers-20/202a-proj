module unpack_one_hot (
    input  wire         sign,
    input  wire         size,
    input  wire [2:0]   one_hot_selector,
    input  wire [255:0] source_reg,
    output reg  [511:0] destination_reg
);

    integer i;

    always @(*) begin
        // Default initialization
        destination_reg = 512'd0;

        case (one_hot_selector)
            // 1-bit segments -> 8-bit segments (64 elements fill 512 bits)
            3'b001: begin
                for (i = 0; i < 64; i = i + 1) begin
                    destination_reg[i*8 +: 8] = sign ? {{7{source_reg[i]}}, source_reg[i]}
                                                     : {7'd0, source_reg[i]};
                end
            end

            // 2-bit segments -> 8-bit segments (64 elements)
            3'b010: begin
                for (i = 0; i < 64; i = i + 1) begin
                    destination_reg[i*8 +: 8] = sign ? {{6{source_reg[i*2+1]}}, source_reg[i*2 +: 2]}
                                                     : {6'd0, source_reg[i*2 +: 2]};
                end
            end

            // Size-dependent behavior
            3'b100: begin
                if (size) begin
                    // 8-bit segments -> 16-bit segments (32 elements)
                    for (i = 0; i < 32; i = i + 1) begin
                        destination_reg[i*16 +: 16] = sign ? {{8{source_reg[i*8+7]}}, source_reg[i*8 +: 8]}
                                                           : {8'd0, source_reg[i*8 +: 8]};
                    end
                end else begin
                    // 4-bit segments -> 8-bit segments (64 elements)
                    for (i = 0; i < 64; i = i + 1) begin
                        destination_reg[i*8 +: 8] = sign ? {{4{source_reg[i*4+3]}}, source_reg[i*4 +: 4]}
                                                         : {4'd0, source_reg[i*4 +: 4]};
                    end
                end
            end

            // Default: pass source register through (zero-extended to 512 bits)
            default: begin
                destination_reg = {256'd0, source_reg};
            end
        endcase
    end

endmodule
