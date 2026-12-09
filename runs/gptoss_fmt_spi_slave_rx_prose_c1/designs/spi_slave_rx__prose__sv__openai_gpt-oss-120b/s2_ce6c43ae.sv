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
    // Synchronizers for asynchronous inputs (2‑stage)
    // ------------------------------------------------------------
    logic sclk_sync_d, sclk_sync_q;
    logic cs_n_sync_d, cs_n_sync_q;
    logic mosi_sync_d, mosi_sync_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_d <= 1'b0;
            sclk_sync_q <= 1'b0;
            cs_n_sync_d <= 1'b1;
            cs_n_sync_q <= 1'b1;
            mosi_sync_d <= 1'b0;
            mosi_sync_q <= 1'b0;
        end else begin
            // double flop synchronizers
            sclk_sync_d <= sclk;
            sclk_sync_q <= sclk_sync_d;

            cs_n_sync_d <= cs_n;
            cs_n_sync_q <= cs_n_sync_d;

            mosi_sync_d <= mosi;
            mosi_sync_q <= mosi_sync_d;
        end
    end

    // ------------------------------------------------------------
    // Edge detection in clk domain
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_d && !sclk_sync_q;   // one‑cycle pulse on rising edge

    // ------------------------------------------------------------
    // Receiver registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;        // counts 0‑7 bits within a byte

    // ------------------------------------------------------------
    // Main state machine (idle vs receiving)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data      <= 8'd0;
            valid     <= 1'b0;
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
        end else begin
            if (cs_n_sync_d) begin                     // chip select inactive => idle
                bit_cnt <= 3'd0;
                valid   <= 1'b0;
            end else begin                               // cs_n asserted (active low)
                if (sclk_rising) begin
                    // shift in MOSI bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync_d};

                    if (bit_cnt == 3'd7) begin          // 8th bit captured
                        data  <= {shift_reg[6:0], mosi_sync_d};
                        valid <= 1'b1;                  // one‑cycle pulse
                        bit_cnt <= 3'd0;                // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                        valid   <= 1'b0;
                    end
                end else begin
                    valid <= 1'b0;                      // no new valid pulse this cycle
                end
            end
        end
    end

endmodule
