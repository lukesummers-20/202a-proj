module nbit_swizzling #(
    parameter DATA_WIDTH = 64
)(
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic [1:0]            sel,
    output logic [DATA_WIDTH-1:0] data_out
);

    always_comb begin : swizzle
        integer chunk;
        integer base;
        integer i;

        // Select the size of each reversal section based on sel
        case (sel)
            2'd0:    chunk = DATA_WIDTH;      // reverse entire input
            2'd1:    chunk = DATA_WIDTH / 2;  // two halves
            2'd2:    chunk = DATA_WIDTH / 4;  // four sections
            2'd3:    chunk = DATA_WIDTH / 8;  // eight sections
            default: chunk = 1;               // pass-through (output equals input)
        endcase

        // Reverse each chunk: bit i maps to bit (2*base + chunk - 1 - i)
        for (i = 0; i < DATA_WIDTH; i = i + 1) begin
            base = (i / chunk) * chunk;
            data_out[i] = data_in[2*base + chunk - 1 - i];
        end
    end

endmodule
