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

    // Occupancy counter (one extra bit to distinguish full from empty)
    logic [ADDR_WIDTH:0] count;

    // Status flags
    assign empty = (count == '0);
    assign full  = (count == DEPTH);

    // Operation qualifiers
    wire do_write = write_en && !full;
    wire do_read  = read_en  && !empty;

    // Stack pointer indices
    wire [ADDR_WIDTH-1:0] wr_idx = count[ADDR_WIDTH-1:0];
    wire [ADDR_WIDTH-1:0] rd_idx = count[ADDR_WIDTH-1:0] - 1'b1;

    integer i;

    always_ff @(posedge clock) begin
        if (reset) begin
            count    <= '0;
            data_out <= '0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                mem[i] <= '0;
            end
        end else begin
            // Read: output top-of-stack, pop
            if (do_read) begin
                data_out <= mem[rd_idx];
            end

            // Write: push (uses pre-read count for index)
            if (do_write) begin
                mem[wr_idx] <= data_in;
            end

            // Update occupancy
            case ({do_write, do_read})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end

endmodule
