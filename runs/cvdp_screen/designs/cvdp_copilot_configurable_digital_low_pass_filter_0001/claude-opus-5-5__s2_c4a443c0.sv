module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    parameter int NBW_MULT    = DATA_WIDTH + COEFF_WIDTH
) (
    input  logic                                     clk,
    input  logic                                     reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]           data_in,
    input  logic                                     valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]          coeffs,
    output logic signed [NBW_MULT+$clog2(NUM_TAPS)-1:0] data_out,
    output logic                                     valid_out
);

    localparam int NBW_MULT_I = DATA_WIDTH + COEFF_WIDTH;
    localparam int NBW_OUT    = NBW_MULT_I + $clog2(NUM_TAPS);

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
    logic signed [NBW_MULT_I-1:0]  mult_arr  [NUM_TAPS];

    genvar g;
    generate
        for (g = 0; g < NUM_TAPS; g++) begin : g_unpack
            assign data_arr[g]  = data_reg[g*DATA_WIDTH +: DATA_WIDTH];
            assign coeff_arr[g] = coeffs_reg[g*COEFF_WIDTH +: COEFF_WIDTH];
            assign mult_arr[g]  = NBW_MULT_I'($signed(data_arr[g]) *
                                              $signed(coeff_arr[NUM_TAPS-1-g]));
        end
    endgenerate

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
