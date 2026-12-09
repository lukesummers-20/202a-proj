module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,   // Total number of input samples (N > 1)
    parameter int DATA_WIDTH = 16,  // Bit-width of each sample (DATA_WIDTH > 1)
    parameter int DEC_FACTOR = 4    // Decimation factor (must divide N)
) (
    input  logic                              clk,
    input  logic                              reset,      // Asynchronous, active high
    input  logic                              valid_in,
    input  logic [DATA_WIDTH*N-1:0]           data_in,    // N packed signed samples
    output logic                              valid_out,
    output logic [DATA_WIDTH*(N/DEC_FACTOR)-1:0] data_out,  // Packed decimated samples
    output logic [DATA_WIDTH-1:0]             peak_value  // Max of decimated samples
);

    localparam int NUM_OUT = N / DEC_FACTOR;

    // ------------------------------------------------------------------
    // Input data registering
    // ------------------------------------------------------------------
    logic [DATA_WIDTH*N-1:0] data_reg;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            data_reg  <= '0;
            valid_out <= 1'b0;
        end else begin
            data_reg  <= data_in;
            valid_out <= valid_in;
        end
    end

    // ------------------------------------------------------------------
    // Input unpacking (sample 0 is the most significant slot, matching
    // the packing order of the usage example)
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] samples [N];

    always_comb begin
        for (int i = 0; i < N; i++) begin
            samples[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // ------------------------------------------------------------------
    // Decimation: select every DEC_FACTOR-th sample
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] dec_samples [NUM_OUT];

    always_comb begin
        for (int j = 0; j < NUM_OUT; j++) begin
            dec_samples[j] = samples[j*DEC_FACTOR];
        end
    end

    // ------------------------------------------------------------------
    // Output packing of decimated samples (sample 0 in MSB slot)
    // ------------------------------------------------------------------
    always_comb begin
        data_out = '0;
        for (int j = 0; j < NUM_OUT; j++) begin
            data_out[(NUM_OUT-1-j)*DATA_WIDTH +: DATA_WIDTH] = dec_samples[j];
        end
    end

    // ------------------------------------------------------------------
    // Peak detection (signed comparison)
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] peak_comb;

    always_comb begin
        peak_comb = dec_samples[0];
        for (int j = 1; j < NUM_OUT; j++) begin
            if (dec_samples[j] > peak_comb) begin
                peak_comb = dec_samples[j];
            end
        end
    end

    assign peak_value = peak_comb;

endmodule
