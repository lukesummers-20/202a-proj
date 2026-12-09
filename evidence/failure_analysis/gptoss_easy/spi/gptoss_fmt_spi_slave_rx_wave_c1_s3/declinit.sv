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
    // 1. Synchronize asynchronous inputs to clk domain
    // ------------------------------------------------------------
    logic sclk_sync,  sclk_sync_q;
    logic cs_sync,    cs_sync_q;
    logic mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync     <= 1'b0;
            sclk_sync_q   <= 1'b0;
            cs_sync       <= 1'b1;   // cs_n idle high
            cs_sync_q     <= 1'b1;
            mosi_sync     <= 1'b0;
        end else begin
            sclk_sync_q   <= sclk_sync;
            sclk_sync     <= sclk;          // first flop
            cs_sync_q     <= cs_sync;
            cs_sync       <= cs_n;          // first flop
            mosi_sync     <= mosi;          // single flop is enough for data
        end
    end

    // Edge detection on synchronized signals
    logic sclk_rising; assign sclk_rising = sclk_sync && !sclk_sync_q;
    logic cs_falling; assign cs_falling = cs_sync && !cs_sync_q;   // cs_n goes low (active)
    logic cs_active; assign cs_active = !cs_sync;                // low means active

    // ------------------------------------------------------------
    // 2. Shift register and bit counter
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0..7
    logic [7:0] shift_reg;

    // Default assignments
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Emit valid pulse for exactly one cycle
            valid <= 1'b0;

            // Chip‑select transition: start of a new byte boundary
            if (cs_falling) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
            // Only process bits while CS is asserted low
            else if (cs_active) begin
                if (sclk_rising) begin
                    // Shift in the new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync};

                    if (bit_cnt == 3'd7) begin
                        // Byte complete
                        data  <= {shift_reg[6:0], mosi_sync};
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;   // start next byte immediately
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // When CS is not active, keep counters cleared
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end

endmodule
