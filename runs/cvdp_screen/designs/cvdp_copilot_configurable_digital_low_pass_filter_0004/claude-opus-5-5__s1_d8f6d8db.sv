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

    logic [DATA_WIDTH*N-1:0]          data_reg;
    logic signed [DATA_WIDTH-1:0]     samples   [0:N-1];
    logic signed [DATA_WIDTH-1:0]     decimated [0:M-1];
    logic signed [DATA_WIDTH-1:0]     peak;

    // Input registering
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            data_reg <= '0;
        else if (valid_in)
            data_reg <= data_in;
    end

    // Valid control
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            valid_out <= 1'b0;
        else
            valid_out <= valid_in;
    end

    // Unpacking: sample 0 is the most significant word
    always_comb begin
        for (int i = 0; i < N; i++) begin
            samples[i] = data_reg[(N-1-i)*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // Decimation
    always_comb begin
        for (int i = 0; i < M; i++) begin
            decimated[i] = samples[i*DEC_FACTOR];
        end
    end

    // Peak detection
    always_comb begin
        peak = decimated[0];
        for (int i = 1; i < M; i++) begin
            if (decimated[i] > peak)
                peak = decimated[i];
        end
    end

    assign peak_value = peak;

    // Output packing: decimated[0] at most significant word
    always_comb begin
        for (int i = 0; i < M; i++) begin
            data_out[(M-1-i)*DATA_WIDTH +: DATA_WIDTH] = decimated[i];
        end
    end

endmodule
