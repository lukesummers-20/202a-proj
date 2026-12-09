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
    // Synchronize asynchronous inputs to clk domain (2‑stage)
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_sync0,   cs_sync1;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            cs_sync0   <= 1'b1;   // cs_n idle high
            cs_sync1   <= 1'b1;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;
            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge) in the clock domain
    // ------------------------------------------------------------
    logic sclk_sync_prev;
    always_ff @(posedge clk) begin
        if (!rst_n) sclk_sync_prev <= 1'b0;
        else        sclk_sync_prev <= sclk_sync1;
    end
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 && !sclk_sync_prev;

    // ------------------------------------------------------------
    // Chip‑select active flag (active‑low)
    // ------------------------------------------------------------
    logic cs_active;
    assign cs_active = ~cs_sync1;   // 1 when cs_n is low

    // ------------------------------------------------------------
    // Receiver state: shift register and bit counter
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;       // counts 0‑7
    // Output registers are already declared as logic

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default pulse de‑assertion
            valid <= 1'b0;

            // When CS is inactive, discard any partial byte
            if (!cs_active) begin
                shift_reg <= 8'd0;
                bit_cnt   <= 3'd0;
            end else if (sclk_rising) begin
                // Shift in the sampled MOSI bit (MSB first)
                shift_reg <= {shift_reg[6:0], mosi_sync1};

                if (bit_cnt == 3'd7) begin
                    // Complete byte received
                    data  <= {shift_reg[6:0], mosi_sync1}; // assemble final byte
                    valid <= 1'b1;                         // pulse for one clk
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;                     // ready for next byte
                end else begin
                    bit_cnt <= bit_cnt + 1'b1;
                end
            end
        end
    end

endmodule
