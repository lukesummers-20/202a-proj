module sync_lifo #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 3
)(
    input  logic                    clock,
    input  logic                    reset,
    input  logic                    write_en,
    input  logic                    read_en,
    input  logic [DATA_WIDTH-1:0]   data_in,
    output logic                    empty,
    output logic                    full,
    output logic [DATA_WIDTH-1:0]   data_out
);

    localparam DEPTH = 1 << ADDR_WIDTH;

    // Memory array
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Stack pointer: number of valid entries (0 .. DEPTH)
    logic [ADDR_WIDTH:0] sp;

    // Status flags
    assign empty = (sp == '0);
    assign full  = (sp == DEPTH[ADDR_WIDTH:0]);

    // Effective operations
    logic wr_ok;
    logic rd_ok;
    assign wr_ok = write_en && !full;
    assign rd_ok = read_en  && !empty;

    integer i;

    always_ff @(posedge clock) begin
        if (reset) begin
            sp       <= '0;
            data_out <= '0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                mem[i] <= '0;
            end
        end else begin
            if (rd_ok && wr_ok) begin
                // Simultaneous read and write: pop top, then push new data
                // into the same slot; pointer remains unchanged.
                data_out            <= mem[sp[ADDR_WIDTH-1:0] - 1'b1];
                mem[sp[ADDR_WIDTH-1:0] - 1'b1] <= data_in;
            end else if (rd_ok) begin
                // Pop: output top entry and decrement pointer
                data_out <= mem[sp[ADDR_WIDTH-1:0] - 1'b1];
                sp       <= sp - 1'b1;
            end else if (wr_ok) begin
                // Push: store at current pointer and increment
                mem[sp[ADDR_WIDTH-1:0]] <= data_in;
                sp                      <= sp + 1'b1;
            end
            // Underflow (read when empty) and overflow (write when full):
            // no change to pointer, memory, or data_out.
        end
    end

endmodule
