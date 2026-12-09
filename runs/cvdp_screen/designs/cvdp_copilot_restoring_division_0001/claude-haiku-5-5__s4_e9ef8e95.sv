module restoring_division #(
    parameter WIDTH = 6
)(
    input  wire             clk,
    input  wire             rst,       // active-low asynchronous reset
    input  wire             start,
    input  wire [WIDTH-1:0] dividend,
    input  wire [WIDTH-1:0] divisor,
    output reg  [WIDTH-1:0] quotient,
    output reg  [WIDTH-1:0] remainder,
    output reg              valid
);

    localparam CW = (WIDTH < 2) ? 1 : $clog2(WIDTH);

    reg [WIDTH-1:0] dvd_reg;   // dividend being shifted out MSB-first
    reg [WIDTH-1:0] dsr_reg;   // registered divisor
    reg [WIDTH-1:0] rem_reg;   // partial remainder (always < divisor)
    reg [WIDTH-1:0] quo_reg;   // quotient being built
    reg [CW-1:0]    cnt;       // iteration counter
    reg             busy;

    // Shift step: remainder shifted left, next dividend MSB appended
    wire [WIDTH:0] shifted = {rem_reg, dvd_reg[WIDTH-1]};

    // Trial subtraction (WIDTH+1 bits; MSB is the sign bit since rem < divisor)
    wire [WIDTH:0] diff = shifted - {1'b0, dsr_reg};

    // MSB of diff = 0 means divisor fits
    wire fits = ~diff[WIDTH];

    // Next-state values for this iteration
    wire [WIDTH-1:0] rem_next = fits ? diff[WIDTH-1:0] : shifted[WIDTH-1:0];
    wire [WIDTH-1:0] quo_next = (quo_reg << 1) | {{(WIDTH-1){1'b0}}, fits};

    always @(posedge clk or negedge rst) begin
        if (!rst) begin
            quotient  <= {WIDTH{1'b0}};
            remainder <= {WIDTH{1'b0}};
            valid     <= 1'b0;
            busy      <= 1'b0;
            cnt       <= {CW{1'b0}};
            dvd_reg   <= {WIDTH{1'b0}};
            dsr_reg   <= {WIDTH{1'b0}};
            rem_reg   <= {WIDTH{1'b0}};
            quo_reg   <= {WIDTH{1'b0}};
        end else begin
            valid <= 1'b0;

            if (start && !busy) begin
                // Initialization
                dvd_reg <= dividend;
                dsr_reg <= divisor;
                rem_reg <= {WIDTH{1'b0}};
                quo_reg <= {WIDTH{1'b0}};
                cnt     <= {CW{1'b0}};
                busy    <= 1'b1;
            end else if (busy) begin
                // Shift and subtract / restore
                dvd_reg <= dvd_reg << 1;
                rem_reg <= rem_next;
                quo_reg <= quo_next;
                cnt     <= cnt + 1'b1;

                if (cnt == WIDTH - 1) begin
                    quotient  <= quo_next;
                    remainder <= rem_next;
                    valid     <= 1'b1;
                    busy      <= 1'b0;
                end
            end
        end
    end

endmodule
