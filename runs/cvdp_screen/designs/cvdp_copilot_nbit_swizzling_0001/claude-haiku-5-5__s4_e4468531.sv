module nbit_swizzling #(
    parameter int DATA_WIDTH = 64
) (
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic [1:0]            sel,
    output logic [DATA_WIDTH-1:0] data_out
);

    // Section size for the selected configuration
    integer sec_size;
    integer sec_base;
    integer sec_off;

    always_comb begin
        data_out = data_in;

        case (sel)
            2'd0:    sec_size = DATA_WIDTH;      // reverse entire input
            2'd1:    sec_size = DATA_WIDTH / 2;  // two sections
            2'd2:    sec_size = DATA_WIDTH / 4;  // four sections
            2'd3:    sec_size = DATA_WIDTH / 8;  // eight sections
            default: sec_size = 0;               // pass-through
        endcase

        if (sec_size != 0) begin
            for (int i = 0; i < DATA_WIDTH; i++) begin
                sec_base = (i / sec_size) * sec_size;
                sec_off  = i % sec_size;
                data_out[i] = data_in[sec_base + (sec_size - 1 - sec_off)];
            end
        end
    end

endmodule
