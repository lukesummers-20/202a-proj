module FILO_RTL #(
    parameter DATA_WIDTH = 8,
    parameter FILO_DEPTH = 16
)(
    input  wire                   clk,
    input  wire                   reset,   // asynchronous, active HIGH
    input  wire                   push,
    input  wire                   pop,
    input  wire [DATA_WIDTH-1:0]  data_in,
    output reg  [DATA_WIDTH-1:0]  data_out,
    output reg                    full,
    output reg                    empty
);

    localparam PTR_W = (FILO_DEPTH < 2) ? 1 : $clog2(FILO_DEPTH + 1);

    reg [DATA_WIDTH-1:0] mem [0:FILO_DEPTH-1];
    reg [PTR_W-1:0]      top;   // number of stored elements / next free index

    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            top   <= {PTR_W{1'b0}};
            full  <= 1'b0;
            empty <= 1'b1;
        end
        else begin
            if (empty && push && pop) begin
                // Feedthrough: FILO empty, push and pop together.
                // data_in goes straight to data_out, not stored.
                data_out <= data_in;
            end
            else if (do_push && do_pop) begin
                // Simultaneous push and pop on a non-empty FILO:
                // pop the top element and replace it with data_in.
                // Occupancy is unchanged.
                data_out      <= mem[top-1];
                mem[top-1]    <= data_in;
            end
            else if (do_push) begin
                mem[top] <= data_in;
                top      <= top + 1'b1;
                empty    <= 1'b0;
                if ((top + 1) == FILO_DEPTH)
                    full <= 1'b1;
            end
            else if (do_pop) begin
                data_out <= mem[top-1];
                top      <= top - 1'b1;
                full     <= 1'b0;
                if ((top - 1) == 0)
                    empty <= 1'b1;
            end
        end
    end

endmodule
