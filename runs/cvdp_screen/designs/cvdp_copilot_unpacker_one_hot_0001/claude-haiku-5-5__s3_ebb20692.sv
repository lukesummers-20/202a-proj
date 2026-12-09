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
            3'b001: begin
                // Each 1-bit segment -> 8-bit segment (64 segments fit in 512 bits)
                for (i = 0; i < 64; i = i + 1) begin
                    if (sign)
                        destination_reg[i*8 +: 8] = {8{source_reg[i]}};
                    else
                        destination_reg[i*8 +: 8] = {7'b0, source_reg[i]};
                end
            end

            3'b010: begin
                // Each 2-bit segment -> 8-bit segment (64 segments fit in 512 bits)
                for (i = 0; i < 64; i = i + 1) begin
                    if (sign)
                        destination_reg[i*8 +: 8] = {{6{source_reg[i*2+1]}}, source_reg[i*2 +: 2]};
                    else
                        destination_reg[i*8 +: 8] = {6'b0, source_reg[i*2 +: 2]};
                end
            end

            3'b100: begin
                if (size) begin
                    // Each 8-bit segment -> 16-bit segment (32 segments)
                    for (i = 0; i < 32; i = i + 1) begin
                        if (sign)
                            destination_reg[i*16 +: 16] = {{8{source_reg[i*8+7]}}, source_reg[i*8 +: 8]};
                        else
                            destination_reg[i*16 +: 16] = {8'b0, source_reg[i*8 +: 8]};
                    end
                end else begin
                    // Each 4-bit segment -> 8-bit segment (64 segments)
                    for (i = 0; i < 64; i = i + 1) begin
                        if (sign)
                            destination_reg[i*8 +: 8] = {{4{source_reg[i*4+3]}}, source_reg[i*4 +: 4]};
                        else
                            destination_reg[i*8 +: 8] = {4'b0, source_reg[i*4 +: 4]};
                    end
                end
            end

            default: begin
                // Pass-through: source_reg assigned directly (zero-extended to 512 bits)
                destination_reg = {256'd0, source_reg};
            end
        endcase
    end

endmodule
