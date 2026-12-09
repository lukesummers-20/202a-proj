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
    // Synchronizers for async inputs (2‑stage)
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1; // idle high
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

    // --------------------------------------------------------------------
    // Edge detection and state machine
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync1 && sclk_sync0;   // rising edge in clk domain

    // Shift register, bit counter, and output logic
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // 0‑7

    // Default output after reset
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default valid is low each cycle
            valid <= 1'b0;

            if (cs_n_sync1) begin
                // Chip select inactive – idle state
                bit_cnt <= 3'd0;
                // data and shift_reg retain their values
            end else begin
                // CS active (low)
                if (sclk_rising) begin
                    if (bit_cnt < 3'd7) begin
                        // Capture intermediate bits
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_cnt   <= bit_cnt + 1;
                    end else begin
                        // Capture final bit, produce byte
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        data      <= {shift_reg[6:0], mosi_sync1};
                        valid     <= 1'b1;        // one‑cycle pulse
                        bit_cnt   <= 3'd0;        // ready for next byte
                    end
                end
                // No sclk edge – keep current state, valid already cleared
            end
        end
    end
endmodule
