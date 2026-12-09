module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,
    parameter int DATA_WIDTH = 16,
    parameter int DEC_FACTOR = 4
) (
    input  logic                                    clk,
    input  logic                                    reset,
    input  logic                                    valid_in,
    input  logic [DATA_WIDTH*N-1:0]                 data_in,
    output logic                                    valid_out,
    output logic [DATA_WIDTH*(N/DEC_FACTOR)-1:0]    data_out,
    output logic [DATA_WIDTH-1:0]                   peak_value
);

    localparam int M = N / DEC_FACTOR;

    // Input register
    logic [DATA_WIDTH*N-1:0] data_reg;

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            data_reg <= '0;
        end else if (valid_in) begin
            data_reg <= data_in;
        end
    end

    // Valid control
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_in;
        end
    end

    // Unpacking: sample 0 is the most significant word
    logic signed [DATA_WIDTH-1:0] samples [0:N-1];

    always_comb begin
        for (int i = 0; i < N; i++) begin
            samples[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // Decimation
    logic signed [DATA_WIDTH-1:0] dec_samples [0:M-1];

    always_comb begin
        for (int j = 0; j < M; j++) begin
            dec_samples[j] = samples[j*DEC_FACTOR];
        end
    end

    // Peak detection
    logic signed [DATA_WIDTH-1:0] peak_tmp;

    always_comb begin
        peak_tmp = dec_samples[0];
        for (int j = 1; j < M; j++) begin
            if (dec_samples[j] > peak_tmp) begin
                peak_tmp = dec_samples[j];
            end
        end
        peak_value = peak_tmp;
    end

    // Output packing: decimated sample 0 is the most significant word
    always_comb begin
        data_out = '0;
        for (int j = 0; j < M; j++) begin
            data_out[(M-1-j)*DATA_WIDTH +: DATA_WIDTH] = dec_samples[j];
        end
    end

endmodule
