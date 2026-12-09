module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    parameter int NBW_MULT    = DATA_WIDTH + COEFF_WIDTH
) (
    input  logic                                         clk,
    input  logic                                         reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]               data_in,
    input  logic                                         valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]              coeffs,
    output logic signed [NBW_MULT+$clog2(NUM_TAPS)-1:0]  data_out,
    output logic                                         valid_out
);

    localparam int NBW_OUT = NBW_MULT + $clog2(NUM_TAPS);

    // Registered inputs
    logic [DATA_WIDTH*NUM_TAPS-1:0]  data_reg;
    logic [COEFF_WIDTH*NUM_TAPS-1:0] coeffs_reg;

    always_ff @(posedge clk) begin
        if (reset) begin
            data_reg   <= '0;
            coeffs_reg <= '0;
            valid_out  <= 1'b0;
        end else begin
            valid_out <= valid_in;
            if (valid_in) begin
                data_reg   <= data_in;
                coeffs_reg <= coeffs;
            end
        end
    end

    // 2D representation
    logic signed [DATA_WIDTH-1:0]  data_arr  [NUM_TAPS];
    logic signed [COEFF_WIDTH-1:0] coeff_arr [NUM_TAPS];
    logic signed [NBW_MULT-1:0]    mult_arr  [NUM_TAPS];

    always_comb begin
        for (int i = 0; i < NUM_TAPS; i++) begin
            data_arr[i]  = data_reg[i*DATA_WIDTH +: DATA_WIDTH];
            coeff_arr[i] = coeffs_reg[i*COEFF_WIDTH +: COEFF_WIDTH];
        end
    end

    // Element-wise multiplication with reversed coefficients
    always_comb begin
        for (int i = 0; i < NUM_TAPS; i++) begin
            mult_arr[i] = NBW_MULT'(signed'(data_arr[i])) * NBW_MULT'(signed'(coeff_arr[NUM_TAPS-1-i]));
        end
    end

    // Summation
    logic signed [NBW_OUT-1:0] sum;
    always_comb begin
        sum = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            sum = sum + NBW_OUT'(mult_arr[i]);
        end
    end

    assign data_out = sum;

endmodule
