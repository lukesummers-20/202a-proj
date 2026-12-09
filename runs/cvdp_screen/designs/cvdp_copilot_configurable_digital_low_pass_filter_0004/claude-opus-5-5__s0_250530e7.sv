module advanced_decimator_with_adaptive_peak_detection #(
    parameter int N          = 8,
    parameter int DATA_WIDTH = 16,
    parameter int DEC_FACTOR = 4
) (
    input  logic                                   clk,
    input  logic                                   reset,
    input  logic                                   valid_in,
    input  logic [DATA_WIDTH*N-1:0]                data_in,
    output logic                                   valid_out,
    output logic [DATA_WIDTH*(N/DEC_FACTOR)-1:0]   data_out,
    output logic [DATA_WIDTH-1:0]                  peak_value
);

    localparam int M = N / DEC_FACTOR;

    logic [DATA_WIDTH*N-1:0]        data_reg;
    logic signed [DATA_WIDTH-1:0]   samples   [0:N-1];
    logic signed [DATA_WIDTH-1:0]   dec_data  [0:M-1];
    logic signed [DATA_WIDTH-1:0]   peak_comb;

    // Input data registering
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            data_reg <= '0;
        else if (valid_in)
            data_reg <= data_in;
    end

    // Validation control
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            valid_out <= 1'b0;
        else
            valid_out <= valid_in;
    end

    // Input unpacking (sample 0 is at MSB)
    always_comb begin
        for (int i = 0; i < N; i++) begin
            samples[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // Decimation
    always_comb begin
        for (int j = 0; j < M; j++) begin
            dec_data[j] = samples[j*DEC_FACTOR];
        end
    end

    // Peak detection (signed)
    always_comb begin
        peak_comb = dec_data[0];
        for (int k = 1; k < M; k++) begin
            if (dec_data[k] > peak_comb)
                peak_comb = dec_data[k];
        end
    end

    assign peak_value = peak_comb;

    // Output packing (decimated sample 0 at MSB)
    always_comb begin
        for (int j = 0; j < M; j++) begin
            data_out[(M-1-j)*DATA_WIDTH +: DATA_WIDTH] = dec_data[j];
        end
    end

endmodule
