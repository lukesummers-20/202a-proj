module sync_lifo #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 3
)(
    input  logic                   clock,
    input  logic                   reset,
    input  logic                   write_en,
    input  logic                   read_en,
    input  logic [DATA_WIDTH-1:0]  data_in,
    output logic                   empty,
    output logic                   full,
    output logic [DATA_WIDTH-1:0]  data_out
);

    localparam DEPTH = 1 << ADDR_WIDTH;

    // Memory array
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Stack pointer: number of valid entries (0..DEPTH)
    logic [ADDR_WIDTH:0] sp;

    assign empty = (sp == 0);
    assign full  = (sp == DEPTH);

    wire do_write = write_en && !full;
    wire do_read  = read_en  && !empty;

    integer i;

    always_ff @(posedge clock) begin
        if (reset) begin
            sp       <= '0;
            data_out <= '0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                mem[i] <= '0;
            end
        end else begin
            // Read operation: output top of stack, underflow holds data_out
            if (do_read) begin
                data_out <= mem[sp[ADDR_WIDTH-1:0] - 1'b1];
            end

            // Write operation: push onto stack, overflow ignored
            if (do_write) begin
                mem[sp[ADDR_WIDTH-1:0]] <= data_in;
            end

            // Pointer update
            case ({do_write, do_read})
                2'b10: sp <= sp + 1'b1;
                2'b01: sp <= sp - 1'b1;
                default: sp <= sp;
            endcase
        end
    end

endmodule
