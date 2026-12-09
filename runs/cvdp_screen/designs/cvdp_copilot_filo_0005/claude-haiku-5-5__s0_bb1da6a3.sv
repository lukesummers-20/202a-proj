module FILO_RTL #(
    parameter DATA_WIDTH = 8,
    parameter FILO_DEPTH = 16
)(
    input  logic                    clk,
    input  logic                    reset,
    input  logic                    push,
    input  logic                    pop,
    input  logic [DATA_WIDTH-1:0]   data_in,
    output logic [DATA_WIDTH-1:0]   data_out,
    output logic                    full,
    output logic                    empty
);

    // Pointer width: enough to represent 0..FILO_DEPTH
    localparam int PTR_W = (FILO_DEPTH < 2) ? 1 : $clog2(FILO_DEPTH + 1);

    logic [PTR_W-1:0]     top;                    // points to next free location
    logic [DATA_WIDTH-1:0] mem [0:FILO_DEPTH-1];  // storage

    // Status flags derived from stack pointer
    assign full  = (top == FILO_DEPTH[PTR_W-1:0]);
    assign empty = (top == {PTR_W{1'b0}});

    // Effective operations
    wire push_en     = push && !full;
    wire pop_en      = pop && !empty;
    wire feedthrough = push && pop && empty;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            top      <= {PTR_W{1'b0}};
            data_out <= {DATA_WIDTH{1'b0}};
        end
        else if (feedthrough) begin
            // Empty FILO with simultaneous push and pop: pass data straight through
            data_out <= data_in;
        end
        else if (push_en && !pop_en) begin
            mem[top] <= data_in;
            top      <= top + 1'b1;
        end
        else if (pop_en && !push_en) begin
            top      <= top - 1'b1;
            data_out <= mem[top - 1'b1];
        end
        else if (pop_en && push_en) begin
            // Pop top element and push new one at the same position; pointer unchanged
            data_out <= mem[top - 1'b1];
            mem[top] <= data_in;
        end
    end

endmodule
