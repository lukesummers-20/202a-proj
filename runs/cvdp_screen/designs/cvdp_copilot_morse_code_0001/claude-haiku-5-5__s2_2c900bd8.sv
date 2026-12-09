module morse_encoder (
    input  logic [7:0] ascii_in,
    output logic [9:0] morse_out,
    output logic [3:0] morse_length
);

    always_comb begin
        // Default: unsupported input produces no Morse output
        morse_out    = 10'b0;
        morse_length = 4'd0;

        case (ascii_in)
            // Letters A-Z
            8'h41: begin morse_out = 10'b0000000001; morse_length = 4'd2; end // A  .-
            8'h42: begin morse_out = 10'b0000001000; morse_length = 4'd4; end // B  -...
            8'h43: begin morse_out = 10'b0000001010; morse_length = 4'd4; end // C  -.-.
            8'h44: begin morse_out = 10'b0000000100; morse_length = 4'd3; end // D  -..
            8'h45: begin morse_out = 10'b0000000000; morse_length = 4'd1; end // E  .
            8'h46: begin morse_out = 10'b0000000010; morse_length = 4'd4; end // F  ..-.
            8'h47: begin morse_out = 10'b0000000110; morse_length = 4'd3; end // G  --.
            8'h48: begin morse_out = 10'b0000000000; morse_length = 4'd4; end // H  ....
            8'h49: begin morse_out = 10'b0000000000; morse_length = 4'd2; end // I  ..
            8'h4A: begin morse_out = 10'b0000000111; morse_length = 4'd4; end // J  .---
            8'h4B: begin morse_out = 10'b0000000101; morse_length = 4'd3; end // K  -.-
            8'h4C: begin morse_out = 10'b0000000100; morse_length = 4'd4; end // L  .-..
            8'h4D: begin morse_out = 10'b0000000011; morse_length = 4'd2; end // M  --
            8'h4E: begin morse_out = 10'b0000000010; morse_length = 4'd2; end // N  -.
            8'h4F: begin morse_out = 10'b0000000111; morse_length = 4'd3; end // O  ---
            8'h50: begin morse_out = 10'b0000000110; morse_length = 4'd4; end // P  .--.
            8'h51: begin morse_out = 10'b0000001101; morse_length = 4'd4; end // Q  --.-
            8'h52: begin morse_out = 10'b0000000010; morse_length = 4'd3; end // R  .-.
            8'h53: begin morse_out = 10'b0000000000; morse_length = 4'd3; end // S  ...
            8'h54: begin morse_out = 10'b0000000001; morse_length = 4'd1; end // T  -
            8'h55: begin morse_out = 10'b0000000001; morse_length = 4'd3; end // U  ..-
            8'h56: begin morse_out = 10'b0000000001; morse_length = 4'd4; end // V  ...-
            8'h57: begin morse_out = 10'b0000000011; morse_length = 4'd3; end // W  .--
            8'h58: begin morse_out = 10'b0000001001; morse_length = 4'd4; end // X  -..-
            8'h59: begin morse_out = 10'b0000001011; morse_length = 4'd4; end // Y  -.--
            8'h5A: begin morse_out = 10'b0000001100; morse_length = 4'd4; end // Z  --..

            // Digits 0-9
            8'h30: begin morse_out = 10'b0000011111; morse_length = 4'd5; end // 0  -----
            8'h31: begin morse_out = 10'b0000001111; morse_length = 4'd5; end // 1  .----
            8'h32: begin morse_out = 10'b0000000111; morse_length = 4'd5; end // 2  ..---
            8'h33: begin morse_out = 10'b0000000011; morse_length = 4'd5; end // 3  ...--
            8'h34: begin morse_out = 10'b0000000001; morse_length = 4'd5; end // 4  ....-
            8'h35: begin morse_out = 10'b0000000000; morse_length = 4'd5; end // 5  .....
            8'h36: begin morse_out = 10'b0000010000; morse_length = 4'd5; end // 6  -....
            8'h37: begin morse_out = 10'b0000011000; morse_length = 4'd5; end // 7  --...
            8'h38: begin morse_out = 10'b0000011100; morse_length = 4'd5; end // 8  ---..
            8'h39: begin morse_out = 10'b0000011110; morse_length = 4'd5; end // 9  ----.

            default: begin
                morse_out    = 10'b0;
                morse_length = 4'd0;
            end
        endcase
    end

endmodule
