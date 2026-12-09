module FILO_RTL #(
    parameter DATA_WIDTH = 8,
    parameter FILO_DEPTH = 16
)(
    input  wire                   clk,
    input  wire                   reset,     // asynchronous, active-HIGH
    input  wire                   push,
    input  wire                   pop,
    input  wire [DATA_WIDTH-1:0]  data_in,
    output reg  [DATA_WIDTH-1:0]  data_out,
    output wire                   full,
    output wire                   empty
);

    // Pointer wide enough to represent 0 .. FILO_DEPTH
    localparam PTR_W = (FILO_DEPTH > 1) ? $clog2(FILO_DEPTH + 1) : 1;

    reg [PTR_W-1:0]      top;                       // stack pointer = number of stored elements
    reg [DATA_WIDTH-1:0] mem [0:FILO_DEPTH-1];      // storage array

    assign full  = (top == FILO_DEPTH);
    assign empty = (top == 0);

    wire do_push = push & ~full;   // push only when not full
    wire do_pop  = pop  & ~empty;  // pop only when not empty

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            top      <= {PTR_W{1'b0}};
            data_out <= {DATA_WIDTH{1'b0}};
        end
        else if (empty && push && pop) begin
            // Feedthrough: FILO empty, push and pop together.
            // data_in is passed directly to data_out, not stored.
            data_out <= data_in;
        end
        else begin
            case ({do_push, do_pop})
                2'b10: begin
                    // Push only
                    mem[top] <= data_in;
                    top      <= top + 1'b1;
                end
                2'b01: begin
                    // Pop only
                    top      <= top - 1'b1;
                    data_out <= mem[top - 1'b1];
                end
                2'b11: begin
                    // Push and pop while not empty:
                    // pop the previous top element, store new data at top
                    data_out <= mem[top - 1'b1];
                    mem[top]  <= data_in;
                    // top unchanged
                end
                default: begin
                    // No operation
                end
            endcase
        end
    end

endmodule
