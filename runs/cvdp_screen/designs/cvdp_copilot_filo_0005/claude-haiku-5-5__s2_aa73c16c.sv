module FILO_RTL #(
    parameter DATA_WIDTH = 8,
    parameter FILO_DEPTH = 16
)(
    input  logic                   clk,
    input  logic                   reset,
    input  logic                   push,
    input  logic                   pop,
    input  logic [DATA_WIDTH-1:0]  data_in,
    output logic [DATA_WIDTH-1:0]  data_out,
    output logic                   full,
    output logic                   empty
);

    localparam int PTR_W = $clog2(FILO_DEPTH + 1);

    logic [DATA_WIDTH-1:0] mem [0:FILO_DEPTH-1];
    logic [PTR_W-1:0]      top;
    logic [PTR_W-1:0]      top_n;

    logic feedthrough;
    logic push_ok;
    logic pop_ok;

    assign feedthrough = push && pop && empty;
    assign push_ok    = push && !full  && !feedthrough;
    assign pop_ok     = pop  && !empty && !feedthrough;

    always_comb begin
        top_n = top;
        if (push_ok && !pop_ok)
            top_n = top + 1'b1;
        else if (pop_ok && !push_ok)
            top_n = top - 1'b1;
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            top      <= '0;
            data_out <= '0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Data path
            if (feedthrough) begin
                data_out <= data_in;
            end else begin
                if (push_ok)
                    mem[top] <= data_in;
                if (pop_ok)
                    data_out <= mem[top - 1'b1];
            end

            // Pointer and status
            top   <= top_n;
            full  <= (top_n == PTR_W'(FILO_DEPTH));
            empty <= (top_n == '0);
        end
    end

endmodule
