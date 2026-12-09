module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,   // Total number of input samples (N > 1)
    parameter int DATA_WIDTH = 16,  // Bit-width of each sample (DATA_WIDTH > 1)
    parameter int DEC_FACTOR = 4    // Decimation factor (must divide N)
) (
    input  logic                              clk,
    input  logic                              reset,      // Asynchronous, active high
    input  logic                              valid_in,
    input  logic [DATA_WIDTH*N-1:0]           data_in,
    output logic                              valid_out,
    output logic [DATA_WIDTH*(N/DEC_FACTOR)-1:0] data_out,
    output logic [DATA_WIDTH-1:0]             peak_value
);

    localparam int NUM_OUT = N / DEC_FACTOR;

    // ------------------------------------------------------------------
    // Input data registering
    // ------------------------------------------------------------------
    logic [DATA_WIDTH*N-1:0] data_q;

    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            data_q <= '0;
        else
            data_q <= data_in;
    end

    // ------------------------------------------------------------------
    // Input unpacking (sample i occupies bits [i*DATA_WIDTH +: DATA_WIDTH])
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] in_samples [N];

    always_comb begin
        for (int i = 0; i < N; i++) begin
            in_samples[i] = data_q[i*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // ------------------------------------------------------------------
    // Decimation: select one sample per DEC_FACTOR group
    // (the last sample of each group, so the example yields {10, 50})
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] dec_samples [NUM_OUT];

    always_comb begin
        for (int k = 0; k < NUM_OUT; k++) begin
            dec_samples[k] = in_samples[k*DEC_FACTOR + DEC_FACTOR - 1];
        end
    end

    // ------------------------------------------------------------------
    // Output packing
    // ------------------------------------------------------------------
    always_comb begin
        for (int k = 0; k < NUM_OUT; k++) begin
            data_out[k*DATA_WIDTH +: DATA_WIDTH] = dec_samples[k];
        end
    end

    // ------------------------------------------------------------------
    // Peak detection (signed comparison)
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] peak_comb;

    always_comb begin
        peak_comb = dec_samples[0];
        for (int k = 1; k < NUM_OUT; k++) begin
            if ($signed(dec_samples[k]) > $signed(peak_comb))
                peak_comb = dec_samples[k];
        end
    end

    assign peak_value = peak_comb;

    // ------------------------------------------------------------------
    // Validation control (1-cycle latency, aligned with data path)
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            valid_out <= 1'b0;
        else
            valid_out <= valid_in;
    end

endmodule
