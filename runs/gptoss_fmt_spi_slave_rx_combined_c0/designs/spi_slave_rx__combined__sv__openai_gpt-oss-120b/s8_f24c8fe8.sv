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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1, sclk_sync_d; // sclk delayed version
    logic mosi_sync0,  mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    // --------------------------------------------------------------------
    // Shift register, bit counter, and output registers
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [7:0] data_reg;
    logic [2:0] bit_cnt;          // counts 0‑7
    logic       valid_reg;

    // --------------------------------------------------------------------
    // Edge detection for sclk (rising edge in the clk domain)
    // --------------------------------------------------------------------
    wire sclk_rising = sclk_sync1 && !sclk_sync_d;

    // Output assignments
    assign data  = data_reg;
    assign valid = valid_reg;

    // --------------------------------------------------------------------
    // Main sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous inputs synchronizers reset
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            sclk_sync_d  <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;
            cs_n_sync1   <= 1'b1;

            // Core registers reset
            shift_reg    <= 8'd0;
            data_reg     <= 8'd0;
            bit_cnt      <= 3'd0;
            valid_reg    <= 1'b0;
        end else begin
            // ------------------------------------------------------------
            // Synchronize the asynchronous inputs
            // ------------------------------------------------------------
            sclk_sync0  <= sclk;
            sclk_sync1  <= sclk_sync0;

            mosi_sync0  <= mosi;
            mosi_sync1  <= mosi_sync0;

            cs_n_sync0  <= cs_n;
            cs_n_sync1  <= cs_n_sync0;

            // Default: no valid pulse
            valid_reg   <= 1'b0;

            // ------------------------------------------------------------
            // SPI receive state machine (no explicit FSM needed)
            // ------------------------------------------------------------
            if (cs_n_sync1) begin
                // Chip select inactive – idle state
                bit_cnt <= 3'd0;
            end else if (sclk_rising) begin
                // Capture a bit on each rising edge of sclk while cs_n is low
                if (bit_cnt < 3'd7) begin
                    shift_reg <= {shift_reg[6:0], mosi_sync1};
                    bit_cnt   <= bit_cnt + 3'd1;
                end else begin // bit_cnt == 7, last bit of the byte
                    data_reg  <= {shift_reg[6:0], mosi_sync1};
                    valid_reg <= 1'b1;          // one‑clk‑cycle pulse
                    bit_cnt   <= 3'd0;           // ready for next byte
                end
            end

            // ------------------------------------------------------------
            // Update delayed version of sclk for edge detection
            // ------------------------------------------------------------
            sclk_sync_d <= sclk_sync1;
        end
    end

endmodule
