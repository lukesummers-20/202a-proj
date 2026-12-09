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
    // Synchronizers for async inputs (2‑stage)
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0,  mosi_sync1;
    logic cs_n_sync0,  cs_n_sync1;

    // ------------------------------------------------------------
    // Edge detection and state
    // ------------------------------------------------------------
    logic        prev_sclk;          // previous synchronized sclk
    logic [2:0]  bit_count;          // counts 0‑7
    logic [6:0]  shift_reg;          // holds bits 7..1

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset all registers
            sclk_sync0  <= 1'b0;
            sclk_sync1  <= 1'b0;
            mosi_sync0  <= 1'b0;
            mosi_sync1  <= 1'b0;
            cs_n_sync0  <= 1'b1;
            cs_n_sync1  <= 1'b1;

            prev_sclk   <= 1'b0;
            bit_count   <= 3'd0;
            shift_reg   <= 7'd0;
            data        <= 8'd0;
            valid       <= 1'b0;
        end else begin
            // 2‑stage synchronizers
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;

            // remember previous sclk value for edge detection
            prev_sclk <= sclk_sync1;

            // default: no valid pulse
            valid <= 1'b0;

            // Idle when CS is high: clear bit counter
            if (cs_n_sync1) begin
                bit_count <= 3'd0;
            end else begin
                // Detect rising edge of synchronized sclk
                if (sclk_sync1 && !prev_sclk) begin
                    if (bit_count < 3'd7) begin
                        // Shift in next bit (MSB first)
                        shift_reg <= {shift_reg[5:0], mosi_sync1};
                        bit_count <= bit_count + 1'b1;
                    end else begin
                        // Final (8th) bit captured, generate data and valid
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;
                        bit_count <= 3'd0;
                        shift_reg <= 7'd0;
                    end
                end
            end
        end
    end
endmodule
