module sync_lifo #(
    parameter DATA_WIDTH = 8,
    parameter ADDR_WIDTH = 3
)(
    input  logic                  clock,
    input  logic                  reset,
    input  logic                  write_en,
    input  logic                  read_en,
    input  logic [DATA_WIDTH-1:0] data_in,
    output logic                  empty,
    output logic                  full,
    output logic [DATA_WIDTH-1:0] data_out
);

    localparam int DEPTH = 1 << ADDR_WIDTH;

    // Memory array
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Stack pointer: counts stored entries (0..DEPTH)
    logic [ADDR_WIDTH:0] sp;

    logic wr_ok;
    logic rd_ok;
    logic [ADDR_WIDTH-1:0] wr_addr;
    logic [ADDR_WIDTH-1:0] top_addr;

    assign empty = (sp == '0);
    assign full  = (sp == DEPTH[ADDR_WIDTH:0]);

    assign wr_ok    = write_en && !full;
    assign rd_ok    = read_en  && !empty;
    assign wr_addr  = sp[ADDR_WIDTH-1:0];
    assign top_addr = sp[ADDR_WIDTH-1:0] - {{(ADDR_WIDTH-1){1'b0}}, 1'b1};

    integer i;

    always_ff @(posedge clock) begin
        if (reset) begin
            sp       <= '0;
            data_out <= '0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                mem[i] <= '0;
            end
        end else begin
            if (wr_ok && rd_ok) begin
                // Simultaneous push and pop: read old top, replace it with new data
                data_out          <= mem[top_addr];
                mem[top_addr]     <= data_in;
                // pointer unchanged
            end else if (wr_ok) begin
                mem[wr_addr] <= data_in;
                sp           <= sp + 1'b1;
            end else if (rd_ok) begin
                data_out <= mem[top_addr];
                sp       <= sp - 1'b1;
            end
            // Overflow (write when full) and underflow (read when empty):
            // no change to memory, pointer, or data_out.
        end
    end

endmodule
