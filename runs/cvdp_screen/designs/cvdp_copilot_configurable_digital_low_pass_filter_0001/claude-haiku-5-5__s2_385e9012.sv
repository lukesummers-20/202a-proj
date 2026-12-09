module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    // Derived internally; do not override externally
    localparam int NBW_MULT   = DATA_WIDTH + COEFF_WIDTH
)(
    input  logic                                   clk,
    input  logic                                   reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]         data_in,
    input  logic                                   valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]        coeffs,
    output logic signed [NBW_MULT+$clog2(NUM_TAPS)-1:0] data_out,
    output logic                                   valid_out
);

    localparam int OUT_W = NBW_MULT + $clog2(NUM_TAPS);

    // Registered packed streams
    logic [DATA_WIDTH*NUM_TAPS-1:0]  data_reg;
    logic [COEFF_WIDTH*NUM_TAPS-1:0] coeff_reg;

    // 2D internal representations
    logic signed [DATA_WIDTH-1:0]  x_arr [NUM_TAPS];
    logic signed [COEFF_WIDTH-1:0] c_arr [NUM_TAPS];

    // Intermediate products and accumulation
    logic signed [NBW_MULT-1:0]    prod [NUM_TAPS];
    logic signed [OUT_W-1:0]       sum;

    // Input/coefficient registers (synchronous reset, update on valid_in)
    always_ff @(posedge clk) begin
        if (reset) begin
            data_reg  <= '0;
            coeff_reg <= '0;
        end else if (valid_in) begin
            data_reg  <= data_in;
            coeff_reg <= coeffs;
        end
    end

    // Output valid pipeline register
    always_ff @(posedge clk) begin
        if (reset)
            valid_out <= 1'b0;
        else
            valid_out <= valid_in;
    end

    // Convert packed registers into 2D arrays
    always_comb begin
        for (int i = 0; i < NUM_TAPS; i++) begin
            x_arr[i] = data_reg[i*DATA_WIDTH +: DATA_WIDTH];
            c_arr[i] = coeff_reg[i*COEFF_WIDTH +: COEFF_WIDTH];
        end
    end

    // Element-wise multiplication with reversed coefficient order
    always_comb begin
        for (int i = 0; i < NUM_TAPS; i++) begin
            prod[i] = x_arr[i] * c_arr[NUM_TAPS-1-i];
        end
    end

    // Combinational summation (sign-extended to output width)
    always_comb begin
        sum = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            sum = sum + prod[i];
        end
    end

    assign data_out = sum;

endmodule
