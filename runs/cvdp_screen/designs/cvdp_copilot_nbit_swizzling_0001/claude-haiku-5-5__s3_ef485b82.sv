module nbit_swizzling #(
    parameter int DATA_WIDTH = 64
) (
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic [1:0]            sel,
    output logic [DATA_WIDTH-1:0] data_out
);

    // Reverse each of nsec equal-sized sections of d independently.
    // nsec = 1 reverses the entire word.
    function automatic logic [DATA_WIDTH-1:0] reverse_sections(
        input logic [DATA_WIDTH-1:0] d,
        input int                    nsec
    );
        logic [DATA_WIDTH-1:0] r;
        int sz;
        int base;
        r  = d;
        sz = DATA_WIDTH / nsec;
        for (int s = 0; s < nsec; s++) begin
            base = s * sz;
            for (int i = 0; i < sz; i++) begin
                r[base + i] = d[base + sz - 1 - i];
            end
        end
        return r;
    endfunction

    always_comb begin
        case (sel)
            2'd0:    data_out = reverse_sections(data_in, 1); // entire word
            2'd1:    data_out = reverse_sections(data_in, 2); // two halves
            2'd2:    data_out = reverse_sections(data_in, 4); // four sections
            2'd3:    data_out = reverse_sections(data_in, 8); // eight sections
            default: data_out = data_in;
        endcase
    end

endmodule
