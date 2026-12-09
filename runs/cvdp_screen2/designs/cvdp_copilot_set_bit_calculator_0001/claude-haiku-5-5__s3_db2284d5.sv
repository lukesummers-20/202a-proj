module SetBitStreamCalculator #(
    parameter p_max_set_bit_count_width = 8   // width of o_set_bit_count
) (
    input  logic                                 i_bit_in,        // serial bit stream
    input  logic                                 i_clk,           // clock
    input  logic                                 i_ready,         // 1 while the stream is being counted
    input  logic                                 i_rst_n,         // active-low asynchronous reset
    output logic [p_max_set_bit_count_width-1:0] o_set_bit_count  // number of 1 bits counted (registered, saturating)
);

    // Previous value of i_ready, sampled on each rising clock edge.
    // Cleared by reset so the first ready-high edge after reset starts a run.
    logic prev_ready;

    // All-ones constant representing the saturation value.
    localparam logic [p_max_set_bit_count_width-1:0] MAX_COUNT = {p_max_set_bit_count_width{1'b1}};

    logic run_start;
    logic run_active;
    logic inc;

    assign run_start  =  i_ready & ~prev_ready;  // rising edge of i_ready: start a new run
    assign run_active =  i_ready &  prev_ready;  // continuing run: count incoming bits
    assign inc        =  run_active & i_bit_in & (o_set_bit_count != MAX_COUNT);

    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            prev_ready      <= 1'b0;
            o_set_bit_count <= '0;
        end else begin
            prev_ready <= i_ready;
            if (run_start) begin
                o_set_bit_count <= '0;
            end else if (inc) begin
                o_set_bit_count <= o_set_bit_count + 1'b1;
            end
        end
    end

endmodule
