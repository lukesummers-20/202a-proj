module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    // Derived internally; do not override externally.
    parameter int NBW_MULT    = DATA_WIDTH + COEFF_WIDTH
)(
    input  logic                                         clk,
    input  logic                                         reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]               data_in,
    input  logic                                         valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]              coeffs,
    output logic [NBW_MULT+$clog2(NUM_TAPS)-1:0]         data_out,
    output logic                                         valid_out
);

    localparam int OUT_W = NBW_MULT + $clog2(NUM_TAPS);

    // Registered packed inputs
    logic [DATA_WIDTH*NUM_TAPS-1:0]  data_reg;
    logic [COEFF_WIDTH*NUM_TAPS-1:0] coeff_reg;

    always_ff @(posedge clk) begin
        if (reset) begin
            data_reg   <= '0;
            coeff_reg  <= '0;
            valid_out  <= 1'b0;
        end else begin
            valid_out <= valid_in;
            if (valid_in) begin
                data_reg  <= data_in;
                coeff_reg <= coeffs;
            end
        end
    end

    // 2D views of the registered data and coefficients
    logic signed [DATA_WIDTH-1:0]  d_arr [NUM_TAPS];
    logic signed [COEFF_WIDTH-1:0] c_arr [NUM_TAPS];
    logic signed [NBW_MULT-1:0]    prod  [NUM_TAPS];
    logic        [OUT_W-1:0]       acc;

    // Combinational convolution: data[i] multiplied by coeff[NUM_TAPS-1-i]
    always_comb begin
        acc = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            d_arr[i] = data_reg[i*DATA_WIDTH +: DATA_WIDTH];
            c_arr[i] = coeff_reg[i*COEFF_WIDTH +: COEFF_WIDTH];
        end

        for (int i = 0; i < NUM_TAPS; i++) begin
            prod[i] = d_arr[i] * c_arr[NUM_TAPS-1-i];
        end

        // Sign-extend each product to OUT_W and accumulate (modular arithmetic
        // is exact since the result fits in OUT_W signed bits)
        for (int i = 0; i < NUM_TAPS; i++) begin
            acc = acc + {{(OUT_W-NBW_MULT){prod[i][NBW_MULT-1]}}, prod[i]};
        end
    end

    assign data_out = acc;

endmodule
