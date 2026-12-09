// ============================================================================
// FILO_RTL : First-In-Last-Out (stack-like) buffer
//
// - Parameterized data width and depth
// - Asynchronous active-HIGH reset
// - Push/pop on rising edge of clk
// - Feedthrough: when empty and push & pop are both asserted, data_in is
//   passed directly to data_out and is not stored in memory
// ============================================================================
module FILO_RTL #(
    parameter DATA_WIDTH = 8,
    parameter FILO_DEPTH = 16
)(
    input  wire                     clk,
    input  wire                     reset,
    input  wire                     push,
    input  wire                     pop,
    input  wire [DATA_WIDTH-1:0]    data_in,
    output wire [DATA_WIDTH-1:0]    data_out,
    output reg                      full,
    output reg                      empty
);

    localparam PTR_W = $clog2(FILO_DEPTH) + 1;

    reg [DATA_WIDTH-1:0] mem [0:FILO_DEPTH-1];
    reg [PTR_W-1:0]      top;   // points to next free location (0..FILO_DEPTH)

    // Operation qualifiers
    wire feedthrough = empty & push & pop;
    wire pop_en      = pop  & ~empty;
    wire push_en     = push & ~full & ~feedthrough;

    // Index of the element currently on top of the stack
    wire [PTR_W-1:0] top_idx = (top == 0) ? {PTR_W{1'b0}} : (top - 1'b1);

    // Output: feedthrough bypass, otherwise top-of-stack element
    assign data_out = feedthrough ? data_in : mem[top_idx];

    integer i;
    reg [PTR_W-1:0] next_top;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            top   <= {PTR_W{1'b0}};
            full  <= 1'b0;
            empty <= 1'b1;
            for (i = 0; i < FILO_DEPTH; i = i + 1)
                mem[i] <= {DATA_WIDTH{1'b0}};
        end else begin
            next_top = top;

            if (feedthrough) begin
                // Data passes straight through; memory and pointer unchanged
                next_top = top;
            end else if (pop_en && push_en) begin
                // Replace the top element (pop then push at same location)
                mem[top_idx] <= data_in;
                next_top     = top;
            end else if (pop_en) begin
                next_top = top - 1'b1;
            end else if (push_en) begin
                mem[top] <= data_in;
                next_top = top + 1'b1;
            end

            top   <= next_top;
            full  <= (next_top == FILO_DEPTH);
            empty <= (next_top == 0);
        end
    end

endmodule
