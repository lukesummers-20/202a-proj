module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,   // Total number of input samples
    parameter int DATA_WIDTH = 16,  // Bit-width of each sample
    parameter int DEC_FACTOR = 4    // Decimation factor (must divide N)
)(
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
    // Input data registering and validation control (1-cycle latency)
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
    // Input unpacking (sample 0 is the first/most significant sample,
    // matching the packing convention of the usage example)
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] samp [N];

    always_comb begin
        for (int i = 0; i < N; i++) begin
            samp[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // ------------------------------------------------------------------
    // Decimation: select samples at indices 0, DEC_FACTOR, 2*DEC_FACTOR, ...
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] dec [M];

    always_comb begin
        for (int j = 0; j < M; j++) begin
            dec[j] = samp[j*DEC_FACTOR];
        end
    end

    // ------------------------------------------------------------------
    // Output packing (first decimated sample occupies the MSB position)
    // ------------------------------------------------------------------
    always_comb begin
        for (int j = 0; j < M; j++) begin
            data_out[(M-1-j)*DATA_WIDTH +: DATA_WIDTH] = dec[j];
        end
    end

    // ------------------------------------------------------------------
    // Peak detection (signed comparison)
    // ------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] peak_comb;

    always_comb begin
        peak_comb = dec[0];
        for (int j = 1; j < M; j++) begin
            if ($signed(dec[j]) > $signed(peak_comb)) begin
                peak_comb = dec[j];
            end
        end
    end

    assign peak_value = peak_comb;

endmodule
