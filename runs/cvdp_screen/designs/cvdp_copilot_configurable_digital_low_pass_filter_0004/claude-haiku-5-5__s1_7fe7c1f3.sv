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

    localparam int M = N / DEC_FACTOR;  // Number of decimated samples

    // ------------------------------------------------------------------
    // Input data registering
    // ------------------------------------------------------------------
    logic [DATA_WIDTH*N-1:0] data_reg;

    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            data_reg <= '0;
        else
            data_reg <= data_in;
    end

    // ------------------------------------------------------------------
    // Validation control
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            valid_out <= 1'b0;
        else
            valid_out <= valid_in;
    end

    // ------------------------------------------------------------------
    // Input unpacking
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] samples [N];

    integer i;
    always_comb begin
        for (i = 0; i < N; i = i + 1) begin
            samples[i] = data_reg[i*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // ------------------------------------------------------------------
    // Decimation
    // Selects one sample per DEC_FACTOR block (last sample of each block),
    // i.e. indices DEC_FACTOR-1, 2*DEC_FACTOR-1, ...
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] dec_samples [M];

    integer k;
    always_comb begin
        for (k = 0; k < M; k = k + 1) begin
            dec_samples[k] = samples[k*DEC_FACTOR + (DEC_FACTOR-1)];
        end
    end

    // ------------------------------------------------------------------
    // Output packing
    // ------------------------------------------------------------------
    integer p;
    always_comb begin
        data_out = '0;
        for (p = 0; p < M; p = p + 1) begin
            data_out[p*DATA_WIDTH +: DATA_WIDTH] = dec_samples[p];
        end
    end

    // ------------------------------------------------------------------
    // Peak detection (signed comparison)
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] peak_comb;

    integer j;
    always_comb begin
        peak_comb = dec_samples[0];
        for (j = 1; j < M; j = j + 1) begin
            if (dec_samples[j] > peak_comb)
                peak_comb = dec_samples[j];
        end
    end

    assign peak_value = peak_comb;

endmodule
