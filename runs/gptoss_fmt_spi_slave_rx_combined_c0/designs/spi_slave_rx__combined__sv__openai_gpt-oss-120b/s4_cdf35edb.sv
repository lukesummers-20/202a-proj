module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // ------------------------------------------------------------
    // 2‑stage synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b11; // cs_n idle high
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge in the clk domain)
    // ------------------------------------------------------------
    logic sclk_prev;
    logic sclk_rising;

    assign sclk_rising = sclk_sync[1] && !sclk_prev; // one‑cycle pulse

    // ------------------------------------------------------------
    // Shift register, bit counter, and output registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0..7
    logic       valid_reg;

    // Output registers
    assign valid = valid_reg;

    // ------------------------------------------------------------
    // Main state machine (synchronous)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
            sclk_prev <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid_reg <= 1'b0;

            if (cs_n_sync[1]) begin
                // Idle state: chip select high
                bit_cnt   <= 3'd0;
            end else begin
                // Active transaction
                if (sclk_rising) begin
                    if (bit_cnt == 3'd7) begin
                        // Last bit of the byte
                        data      <= {shift_reg[6:0], mosi_sync[1]};
                        valid_reg <= 1'b1;
                        shift_reg <= 8'd0; // clear for next byte
                        bit_cnt   <= 3'd0;
                    end else begin
                        // Shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                        bit_cnt   <= bit_cnt + 1;
                    end
                end
            end

            // Update previous synchronized sclk for edge detection
            sclk_prev <= sclk_sync[1];
        end
    end

endmodule
