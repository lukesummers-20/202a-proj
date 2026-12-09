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

    // --------------------------------------------------------------------
    // Edge detection for synchronized SCLK (rising edge)
    // --------------------------------------------------------------------
    logic sclk_prev;
    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_prev <= 1'b0;
        else
            sclk_prev <= sclk_sync_1;
    end
    wire sclk_rising = (~sclk_prev) & sclk_sync_1;

    // --------------------------------------------------------------------
    // Receiver state
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] shift_reg;    // shift register for incoming bits

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: no valid pulse this cycle
            valid <= 1'b0;

            if (cs_n_sync_1) begin
                // Idle: clear bit counter
                bit_cnt <= 3'd0;
            end else if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // Capture next bit
                    shift_reg <= {shift_reg[6:0], mosi_sync_1};
                    bit_cnt   <= bit_cnt + 1;
                end else begin
                    // Last bit of the byte
                    data      <= {shift_reg[6:0], mosi_sync_1};
                    valid     <= 1'b1;          // one‑cycle pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;          // optional clear for next byte
                end
            end
            // If no edge and cs_n asserted low, retain current state
        end
    end
endmodule
