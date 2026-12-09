module unpack_one_hot (
    input  wire         sign,
    input  wire         size,
    input  wire [2:0]   one_hot_selector,
    input  wire [255:0] source_reg,
    output reg  [511:0] destination_reg
);

    integer i;

    // Temporary segment holders
    reg       bit_seg;
    reg [1:0] seg2;
    reg [3:0] seg4;
    reg [7:0] seg8;

    always @(*) begin
        // Default initialization
        destination_reg = 512'd0;
        bit_seg = 1'b0;
        seg2    = 2'd0;
        seg4    = 4'd0;
        seg8    = 8'd0;

        case (one_hot_selector)
            // 1-bit segments -> 8-bit elements (64 elements fit in 512 bits)
            3'b001: begin
                for (i = 0; i < 64; i = i + 1) begin
                    bit_seg = source_reg[i];
                    destination_reg[i*8 +: 8] = {{7{sign & bit_seg}}, bit_seg};
                end
            end

            // 2-bit segments -> 8-bit elements (64 elements fit in 512 bits)
            3'b010: begin
                for (i = 0; i < 64; i = i + 1) begin
                    seg2 = source_reg[i*2 +: 2];
                    destination_reg[i*8 +: 8] = {{6{sign & seg2[1]}}, seg2};
                end
            end

            // Size-dependent behavior
            3'b100: begin
                if (size) begin
                    // 8-bit segments -> 16-bit elements (32 elements fit in 512 bits)
                    for (i = 0; i < 32; i = i + 1) begin
                        seg8 = source_reg[i*8 +: 8];
                        destination_reg[i*16 +: 16] = {{8{sign & seg8[7]}}, seg8};
                    end
                end
                else begin
                    // 4-bit segments -> 8-bit elements (64 elements fit in 512 bits)
                    for (i = 0; i < 64; i = i + 1) begin
                        seg4 = source_reg[i*4 +: 4];
                        destination_reg[i*8 +: 8] = {{4{sign & seg4[3]}}, seg4};
                    end
                end
            end

            // Default: direct assignment (zero-extended to 512 bits)
            default: begin
                destination_reg = {256'd0, source_reg};
            end
        endcase
    end

endmodule
