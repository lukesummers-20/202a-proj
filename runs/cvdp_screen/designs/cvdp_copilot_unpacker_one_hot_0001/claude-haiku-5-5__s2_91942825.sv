module unpack_one_hot (
    input  wire        sign,
    input  wire        size,
    input  wire [2:0]  one_hot_selector,
    input  wire [255:0] source_reg,
    output reg  [511:0] destination_reg
);

    integer i;
    reg [7:0]  seg8;
    reg [15:0] seg16;
    reg [1:0]  seg2;
    reg [3:0]  seg4;
    reg [7:0]  seg8_src;

    always @(*) begin
        destination_reg = 512'd0;
        seg8     = 8'd0;
        seg16    = 16'd0;
        seg2     = 2'd0;
        seg4     = 4'd0;
        seg8_src = 8'd0;

        case (one_hot_selector)
            3'b001: begin
                // Each 1-bit segment -> 8-bit segment (64 segments fit in 512 bits)
                for (i = 0; i < 64; i = i + 1) begin
                    if (sign)
                        seg8 = {8{source_reg[i]}};
                    else
                        seg8 = {7'b0, source_reg[i]};
                    destination_reg[i*8 +: 8] = seg8;
                end
            end

            3'b010: begin
                // Each 2-bit segment -> 8-bit segment (64 segments fit in 512 bits)
                for (i = 0; i < 64; i = i + 1) begin
                    seg2 = source_reg[i*2 +: 2];
                    if (sign)
                        seg8 = {{6{seg2[1]}}, seg2};
                    else
                        seg8 = {6'b0, seg2};
                    destination_reg[i*8 +: 8] = seg8;
                end
            end

            3'b100: begin
                if (size) begin
                    // Each 8-bit segment -> 16-bit segment (32 segments)
                    for (i = 0; i < 32; i = i + 1) begin
                        seg8_src = source_reg[i*8 +: 8];
                        if (sign)
                            seg16 = {{8{seg8_src[7]}}, seg8_src};
                        else
                            seg16 = {8'b0, seg8_src};
                        destination_reg[i*16 +: 16] = seg16;
                    end
                end else begin
                    // Each 4-bit segment -> 8-bit segment (64 segments)
                    for (i = 0; i < 64; i = i + 1) begin
                        seg4 = source_reg[i*4 +: 4];
                        if (sign)
                            seg8 = {{4{seg4[3]}}, seg4};
                        else
                            seg8 = {4'b0, seg4};
                        destination_reg[i*8 +: 8] = seg8;
                    end
                end
            end

            default: begin
                // Direct assignment without unpacking
                destination_reg = {256'd0, source_reg};
            end
        endcase
    end

endmodule
