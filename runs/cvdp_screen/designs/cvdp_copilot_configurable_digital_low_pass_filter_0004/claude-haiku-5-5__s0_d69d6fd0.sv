module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,   // Total number of input samples (N > 1)
    parameter int DATA_WIDTH = 16,  // Bit-width of each sample (DATA_WIDTH > 1)
    parameter int DEC_FACTOR = 4    // Decimation factor (must divide N)
)(
    input  logic                              clk,
    input  logic                              reset,      // Asynchronous, active high
    input  logic                              valid_in,
    input  logic [DATA_WIDTH*N-1:0]           data_in,    // Packed signed samples
    output logic                              valid_out,
    output logic [DATA_WIDTH*(N/DEC_FACTOR)-1:0] data_out,
    output logic [DATA_WIDTH-1:0]             peak_value
);

    // Number of decimated samples
    localparam int M = N / DEC_FACTOR;

    // Elaboration-time check: DEC_FACTOR must be an integer divisor of N
    generate
        if ((N % DEC_FACTOR) != 0) begin : g_dec_check
            $error("DEC_FACTOR (%0d) must be an integer divisor of N (%0d)", DEC_FACTOR, N);
        end
    endgenerate

    // ------------------------------------------------------------------
    // 1. Input data registering
    // ------------------------------------------------------------------
    logic [DATA_WIDTH*N-1:0] data_reg;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            data_reg <= '0;
        end else begin
            data_reg <= data_in;
        end
    end

    // ------------------------------------------------------------------
    // 2. Input unpacking, 3. Decimation, 4. Peak detection, 5. Output packing
    // Sample i (time order) occupies bits [(N-1-i)*DATA_WIDTH +: DATA_WIDTH],
    // so sample 0 is the most significant slot, matching the usage example.
    // ------------------------------------------------------------------
    logic signed [DATA_WIDTH-1:0] samples [N-1:0];
    logic signed [DATA_WIDTH-1:0] dec     [M-1:0];
    logic signed [DATA_WIDTH-1:0] peak_s;

    always_comb begin
        // Unpack
        for (int i = 0; i < N; i++) begin
            samples[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end

        // Decimate: select every DEC_FACTOR-th sample
        for (int j = 0; j < M; j++) begin
            dec[j] = samples[j*DEC_FACTOR];
        end

        // Pack decimated samples; first decimated sample lands in the MSB slot
        for (int j = 0; j < M; j++) begin
            data_out[(M-1-j)*DATA_WIDTH +: DATA_WIDTH] = dec[j];
        end

        // Peak detection (signed comparison)
        peak_s = dec[0];
        for (int j = 1; j < M; j++) begin
            if (dec[j] > peak_s) begin
                peak_s = dec[j];
            end
        end
        peak_value = peak_s;
    end

    // ------------------------------------------------------------------
    // 6. Validation control
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_in;
        end
    end

endmodule
