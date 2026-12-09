module unpack_one_hot (
    input  wire         sign,
    input  wire         size,
    input  wire [2:0]   one_hot_selector,
    input  wire [255:0] source_reg,
    output reg  [511:0] destination_reg
);

    integer i;
    reg [1:0] seg2;
    reg [3:0] seg4;
    reg [7:0] seg8;

    always @(*) begin
        destination_reg = 512'd0;

        case (one_hot_selector)
            3'b001: begin
                // Each 1-bit segment -> 8-bit segment (64 segments fit in 512 bits)
                for (i = 0; i < 64; i = i + 1) begin
                    destination_reg[i*8 +: 8] = {{7{sign & source_reg[i]}}, source_reg[i]};
                end
            end

            3'b010: begin
                // Each 2-bit segment -> 8-bit segment (128 segments)
                for (i = 0; i < 128; i = i + 1) begin
                    seg2 = source_reg[i*2 +: 2];
                    destination_reg[i*8 +: 8] = {{6{sign & seg2[1]}}, seg2};
                end
            end

            3'b100: begin
                if (size) begin
                    // Each 8-bit segment -> 16-bit segment (32 segments)
                    for (i = 0; i < 32; i = i + 1) begin
                        seg8 = source_reg[i*8 +: 8];
                        destination_reg[i*16 +: 16] = {{8{sign & seg8[7]}}, seg8};
                    end
                end else begin
                    // Each 4-bit segment -> 8-bit segment (64 segments)
                    for (i = 0; i < 64; i = i + 1) begin
                        seg4 = source_reg[i*4 +: 4];
                        destination_reg[i*8 +: 8] = {{4{sign & seg4[3]}}, seg4};
                    end
                end
            end

            default: begin
                // Direct assignment (zero-extended to destination width)
                destination_reg = {256'd0, source_reg};
            end
        endcase
    end

endmodule
