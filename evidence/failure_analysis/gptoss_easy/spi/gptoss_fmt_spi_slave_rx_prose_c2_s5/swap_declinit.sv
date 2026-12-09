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
    // Synchronizers for asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b11; // cs_n is high (inactive) after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_sync   <= {cs_sync[0], cs_n};
        end
    end

    // Edge detection (rising edge of sclk) and active‐low chip‑select
    logic sclk_rising; assign sclk_rising = !sclk_sync[1] && sclk_sync[0];
    logic cs_active; assign cs_active = !cs_sync[1];   // 1 when chip select is asserted (low)

    // ------------------------------------------------------------
    // Receiver logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;

    // Default output assignments
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data      <= 8'd0;
            valid     <= 1'b0;
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
        end else begin
            // default: valid low
            valid <= 1'b0;

            // When chip select is not active, keep the receiver idle
            if (!cs_active) begin
                bit_cnt <= 3'd0;
            end
            // Process a bit on each rising edge of sclk while cs is active
            else if (sclk_rising) begin
                // Shift in the synchronized MOSI bit (MSB first)
                shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                if (bit_cnt == 3'd7) begin
                    // Eighth bit captured: update data and generate valid pulse
                    data  <= {shift_reg[6:0], mosi_sync[1]};
                    valid <= 1'b1;
                    bit_cnt <= 3'd0;   // prepare for next byte
                end else begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end
        end
    end
endmodule
