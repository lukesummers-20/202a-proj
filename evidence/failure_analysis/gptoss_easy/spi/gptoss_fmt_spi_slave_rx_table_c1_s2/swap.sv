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
    // Synchronizers for the asynchronous SPI signals (2‑stage)
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_n_sync0, cs_n_sync1;
    logic mosi_sync0, mosi_sync1;

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;       // counts 0‑7

    // ------------------------------------------------------------
    // Edge detection (combinational)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = ~sclk_sync1 & sclk_sync0;   // rising edge after sync

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous inputs synchronizers
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;
            cs_n_sync1 <= 1'b1;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;

            // State
            shift_reg  <= 8'd0;
            bit_count  <= 3'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // ----------------------------------------------------
            // Update synchronizers
            // ----------------------------------------------------
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            // Default output pulse
            valid <= 1'b0;

            // ----------------------------------------------------
            // Event handling (E1‑E4)
            // ----------------------------------------------------
            if (cs_n_sync1) begin
                // E1: chip not selected – idle
                bit_count <= 3'd0;
                // data unchanged, valid stays 0
            end else begin
                // cs_n is active (low)
                if (sclk_rising) begin
                    if (bit_count < 3'd7) begin
                        // E2: shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_count <= bit_count + 3'd1;
                    end else begin
                        // E3: last bit of the byte
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;          // one‑cycle pulse
                        bit_count <= 3'd0;      // start next byte
                    end
                end
                // E4 is implicit: valid already 0 when no byte completed
            end
        end
    end

endmodule
