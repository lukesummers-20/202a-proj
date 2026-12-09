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
    // 1. 2‑stage synchronizers for all asynchronous inputs
    // --------------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1; // cs_n idle high
            cs_n_sync_1 <= 1'b1;
        end else begin
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;
        end
    end

    // Synchronized versions
    logic sclk_sync;
    logic mosi_sync;
    logic cs_n_sync;

    assign sclk_sync = sclk_sync_1;
    assign mosi_sync = mosi_sync_1;
    assign cs_n_sync = cs_n_sync_1;

    // --------------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge in clk domain)
    // --------------------------------------------------------------------
    logic sclk_sync_d; // previous value of sclk_sync
    logic sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_sync_d <= 1'b0;
        else
            sclk_sync_d <= sclk_sync;
    end

    assign sclk_rising = sclk_sync & ~sclk_sync_d;

    // --------------------------------------------------------------------
    // 3. Main receiver logic
    // --------------------------------------------------------------------
    // Bit counter (0‑7)
    logic [2:0] bit_cnt;
    // Shift register for incoming bits
    logic [7:0] shift_reg;

    // Sequential block
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset everything
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid <= 1'b0;

            // Idle condition when chip select is high
            if (cs_n_sync) begin
                bit_cnt <= 3'd0;
                // data and shift_reg retain their values
            end else begin
                // Active transfer: look for sclk rising edges
                if (sclk_rising) begin
                    // Shift in the current MOSI bit
                    shift_reg <= {shift_reg[6:0], mosi_sync};

                    if (bit_cnt == 3'd7) begin
                        // Last bit of the byte received
                        data  <= {shift_reg[6:0], mosi_sync};
                        valid <= 1'b1;          // one‑clk pulse
                        bit_cnt <= 3'd0;        // ready for next byte
                    end else begin
                        // Not yet complete
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
        end
    end

endmodule
