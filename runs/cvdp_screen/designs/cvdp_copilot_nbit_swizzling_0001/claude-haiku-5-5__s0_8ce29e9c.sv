module nbit_swizzling #(
    parameter int DATA_WIDTH = 64
) (
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic [1:0]            sel,
    output logic [DATA_WIDTH-1:0] data_out
);

    always_comb begin
        int blk;
        int base;
        int off;

        // Block size: whole word for sel=0, halves for sel=1,
        // quarters for sel=2, eighths for sel=3.
        // Default (block size 1) leaves the data unchanged.
        case (sel)
            2'd0:    blk = DATA_WIDTH;
            2'd1:    blk = DATA_WIDTH / 2;
            2'd2:    blk = DATA_WIDTH / 4;
            2'd3:    blk = DATA_WIDTH / 8;
            default: blk = 1;
        endcase

        // Reverse the bits within each block of size blk
        for (int i = 0; i < DATA_WIDTH; i++) begin
            base = (i / blk) * blk;
            off  = i - base;
            data_out[i] = data_in[base + (blk - 1 - off)];
        end
    end

endmodule
