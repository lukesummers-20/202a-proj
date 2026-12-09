module nbit_swizzling #(
    parameter int DATA_WIDTH = 64
) (
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic [1:0]            sel,
    output logic [DATA_WIDTH-1:0] data_out
);

    always_comb begin
        int unsigned sec_size;
        int unsigned base;

        // Section size selected by sel:
        // sel=0 -> whole word, sel=1 -> 2 sections, sel=2 -> 4 sections, sel=3 -> 8 sections
        case (sel)
            2'd0:    sec_size = DATA_WIDTH;
            2'd1:    sec_size = DATA_WIDTH / 2;
            2'd2:    sec_size = DATA_WIDTH / 4;
            2'd3:    sec_size = DATA_WIDTH / 8;
            default: sec_size = 0;
        endcase

        if (sec_size == 0) begin
            // Default case: pass input through unchanged
            data_out = data_in;
        end else begin
            for (int unsigned i = 0; i < DATA_WIDTH; i++) begin
                base = (i / sec_size) * sec_size;
                // Bit i within its section maps to the mirrored position in the same section
                data_out[i] = data_in[2*base + sec_size - 1 - i];
            end
        end
    end

endmodule
