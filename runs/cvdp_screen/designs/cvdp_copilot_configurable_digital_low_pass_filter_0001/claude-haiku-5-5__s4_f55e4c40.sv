module low_pass_filter #(
    parameter int DATA_WIDTH  = 16,
    parameter int COEFF_WIDTH = 16,
    parameter int NUM_TAPS    = 8,
    localparam int NBW_MULT   = DATA_WIDTH + COEFF_WIDTH
)(
    input  logic                                         clk,
    input  logic                                         reset,
    input  logic [DATA_WIDTH*NUM_TAPS-1:0]               data_in,
    input  logic                                         valid_in,
    input  logic [COEFF_WIDTH*NUM_TAPS-1:0]              coeffs,
    output logic [NBW_MULT+$clog2(NUM_TAPS)-1:0]         data_out,
    output logic                                         valid_out
);

    localparam int OUT_WIDTH = NBW_MULT + $clog2(NUM_TAPS);

    // 2D internal representation of registered inputs
    logic signed [DATA_WIDTH-1:0]  data_reg  [NUM_TAPS];
    logic signed [COEFF_WIDTH-1:0] coeff_reg [NUM_TAPS];

    // Sequential: register inputs (updated only when valid_in is high), valid pipeline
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

    // Combinational: element-wise multiplication (coefficients reversed) and adder tree
    logic signed [NBW_MULT-1:0]  prod [NUM_TAPS];
    logic signed [OUT_WIDTH-1:0] acc;

    always_comb begin
        acc = '0;
        for (int i = 0; i < NUM_TAPS; i++) begin
            prod[i] = data_reg[i] * coeff_reg[NUM_TAPS-1-i];
            acc     = acc + {{(OUT_WIDTH-NBW_MULT){prod[i][NBW_MULT-1]}}, prod[i]};
        end
    end

    assign data_out = acc;

endmodule
