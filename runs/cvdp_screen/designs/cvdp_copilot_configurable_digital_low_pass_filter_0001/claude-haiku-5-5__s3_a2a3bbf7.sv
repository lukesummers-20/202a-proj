module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,  // Bit-width of input samples (min 2)
    parameter int COEFF_WIDTH = 16,  // Bit-width of coefficients (min 2)
    parameter int NUM_TAPS    = 8    // Number of filter taps (min 2)
)(
    input  logic                                  clk,
    input  logic                                  reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]        data_in,
    input  logic                                  valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]       coeffs,
    output logic signed [NBW_MULT+$clog2(NUM_TAPS)-1:0] data_out,
    output logic                                  valid_out
);

    // Derived parameters (not meant to be set externally)
    localparam int NBW_MULT = DATA_WIDTH + COEFF_WIDTH;
    localparam int OUT_W    = NBW_MULT + $clog2(NUM_TAPS);

    // Registered 2D arrays
    logic signed [DATA_WIDTH-1:0]  data_reg  [NUM_TAPS];
    logic signed [COEFF_WIDTH-1:0] coeff_reg [NUM_TAPS];

    // Sequential: register inputs (on valid_in), register valid, synchronous reset
    always_ff @(posedge clk) begin
        if (reset) begin
            for (int i = 0; i < NUM_TAPS; i++) begin
                data_reg[i]  <= '0;
                coeff_reg[i] <= '0;
            end
            valid_out <= 1'b0;
        end else begin
            if (valid_in) begin
                for (int i = 0; i < NUM_TAPS; i++) begin
                    data_reg[i]  <= data_in[i*DATA_WIDTH +: DATA_WIDTH];
                    coeff_reg[i] <= coeffs[i*COEFF_WIDTH +: COEFF_WIDTH];
                end
            end
            valid_out <= valid_in;
        end
    end

    // Combinational: convolution (reversed coefficient order) and adder-tree style summation
    logic signed [NBW_MULT-1:0] prod;
    logic signed [OUT_W-1:0]    sum;

    always_comb begin
        sum = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            prod = data_reg[i] * coeff_reg[NUM_TAPS-1-i];
            sum  = sum + {{(OUT_W-NBW_MULT){prod[NBW_MULT-1]}}, prod};
        end
        data_out = sum;
    end

endmodule
