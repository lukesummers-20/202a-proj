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
    // 1. 2‑stage synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;
            cs_n_sync1 <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge in the clk domain)
    // ------------------------------------------------------------
    logic prev_sclk;
    logic sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            prev_sclk <= 1'b0;
        else
            prev_sclk <= sclk_sync1;
    end

    assign sclk_rising = sclk_sync1 && !prev_sclk;

    // ------------------------------------------------------------
    // 3. Receiver state (bit counter, shift register, output)
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;        // collecting bits

    // Synchronous reset / idle handling
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync1) begin               // cs_n high → idle
            bit_cnt   <= 3'd0;
            valid     <= 1'b0;
        end else begin                               // cs_n low → active transfer
            if (sclk_rising) begin
                // Shift in the new MOSI bit
                shift_reg <= {shift_reg[6:0], mosi_sync1};

                if (bit_cnt == 3'd7) begin
                    // Last bit of the byte received
                    data  <= {shift_reg[6:0], mosi_sync1};
                    valid <= 1'b1;                     // one‑cycle pulse
                    bit_cnt <= 3'd0;                   // start next byte
                end else begin
                    bit_cnt <= bit_cnt + 3'd1;
                    valid   <= 1'b0;
                end
            end else begin
                // No sclk edge – keep valid low
                valid <= 1'b0;
            end
        end
    end

endmodule
