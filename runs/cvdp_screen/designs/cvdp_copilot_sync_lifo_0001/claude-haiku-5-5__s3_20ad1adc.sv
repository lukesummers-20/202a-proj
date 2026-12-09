module sync_lifo #(
    parameter int DATA_WIDTH = 8,
    parameter int ADDR_WIDTH = 3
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

    // Stack pointer / occupancy counter (one extra bit to distinguish full from empty)
    logic [ADDR_WIDTH:0] sp;

    logic do_wr;
    logic do_rd;
    logic [ADDR_WIDTH-1:0] wr_idx;
    logic [ADDR_WIDTH-1:0] top_idx;

    assign empty = (sp == '0);
    assign full  = (sp == DEPTH[ADDR_WIDTH:0]);

    assign do_wr  = write_en && !full;
    assign do_rd  = read_en && !empty;

    assign wr_idx  = sp[ADDR_WIDTH-1:0];
    assign top_idx = sp[ADDR_WIDTH-1:0] - 1'b1;

    always_ff @(posedge clock) begin
        if (reset) begin
            sp       <= '0;
            data_out <= '0;
            for (int i = 0; i < DEPTH; i++) begin
                mem[i] <= '0;
            end
        end else begin
            // Read: output current top of stack
            if (do_rd) begin
                data_out <= mem[top_idx];
            end

            // Write / replace-top handling
            if (do_wr && do_rd) begin
                // Simultaneous push and pop: the new value replaces the top entry
                mem[top_idx] <= data_in;
            end else if (do_wr) begin
                mem[wr_idx] <= data_in;
            end

            // Pointer update
            case ({do_wr, do_rd})
                2'b10:   sp <= sp + 1'b1;
                2'b01:   sp <= sp - 1'b1;
                default: sp <= sp;
            endcase
        end
    end

endmodule
