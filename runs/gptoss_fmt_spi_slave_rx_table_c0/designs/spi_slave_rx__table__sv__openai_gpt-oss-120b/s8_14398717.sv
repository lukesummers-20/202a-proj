module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // --------------------------------------------------------------------
    // 2‑stage synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // --------------------------------------------------------------------
    // Detection of a rising edge on the synchronized sclk
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync[0] && !sclk_sync[1];

    // --------------------------------------------------------------------
    // Receiver state
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0 … 7
    logic [7:0] shift_reg;        // shift register for incoming bits
    logic [7:0] data_reg;         // registered output byte
    logic       valid_reg;       // registered valid pulse

    // Main sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Event E0
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // Default: no valid pulse unless generated below
            valid_reg <= 1'b0;

            if (cs_n_sync[0]) begin
                // Event E1 – chip not selected
                bit_cnt   <= 3'd0;
                // data_reg remains unchanged
                // shift_reg may stay as‑is
            end else if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // Event E2 – shift in next bit
                    shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                    bit_cnt   <= bit_cnt + 1'b1;
                end else begin
                    // Event E3 – last bit of a byte
                    data_reg  <= {shift_reg[6:0], mosi_sync[0]};
                    valid_reg <= 1'b1;          // one‑cycle pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;          // optional clear
                end
            end
            // Event E4 – everything else: valid already forced to 0
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
