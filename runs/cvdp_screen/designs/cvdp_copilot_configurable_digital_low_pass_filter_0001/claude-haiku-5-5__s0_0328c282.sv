module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    parameter int NBW_MULT    = DATA_WIDTH + COEFF_WIDTH  // Derived; do not override externally
) (
    input  logic                                      clk,
    input  logic                                      reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]            data_in,
    input  logic                                      valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]           coeffs,
    output logic [NBW_MULT+$clog2(NUM_TAPS)-1:0]      data_out,
    output logic                                      valid_out
);

    localparam int NBW_OUT = NBW_MULT + $clog2(NUM_TAPS);

    // Registered packed input streams
    logic [DATA_WIDTH*NUM_TAPS-1:0]  data_q;
    logic [COEFF_WIDTH*NUM_TAPS-1:0] coeff_q;

    // Combinational working variables
    logic signed [NBW_MULT-1:0] prod;
    logic signed [NBW_OUT-1:0]  acc;
    logic signed [DATA_WIDTH-1:0]  d_elem;
    logic signed [COEFF_WIDTH-1:0] c_elem;

    // Input registration with valid gating and synchronous reset
    always_ff @(posedge clk) begin
        if (reset) begin
            data_q    <= '0;
            coeff_q   <= '0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_in;
            if (valid_in) begin
                data_q  <= data_in;
                coeff_q <= coeffs;
            end
        end
    end

    // Convolution: element-wise multiplication with reversed coefficients,
    // followed by accumulation (adder tree synthesized from the loop)
    always_comb begin
        acc = '0;
        prod = '0;
        d_elem = '0;
        c_elem = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            d_elem = $signed(data_q[i*DATA_WIDTH +: DATA_WIDTH]);
            c_elem = $signed(coeff_q[(NUM_TAPS-1-i)*COEFF_WIDTH +: COEFF_WIDTH]);
            prod   = d_elem * c_elem;
            acc    = acc + {{(NBW_OUT-NBW_MULT){prod[NBW_MULT-1]}}, prod};
        end
    end

    assign data_out = acc;

endmodule
