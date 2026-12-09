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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_meta, sclk_sync, sclk_sync_d;
    logic mosi_meta, mosi_sync;
    logic cs_n_meta, cs_n_sync;

    // Synchronize and generate delayed version of sclk for edge detect
    always_ff @(posedge clk) begin
        // sclk synchronizer
        sclk_meta   <= sclk;
        sclk_sync   <= sclk_meta;
        sclk_sync_d <= sclk_sync;          // one‑cycle delayed version

        // mosi synchronizer
        mosi_meta   <= mosi;
        mosi_sync   <= mosi_meta;

        // cs_n synchronizer
        cs_n_meta   <= cs_n;
        cs_n_sync   <= cs_n_meta;
    end

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge, mode‑0)
    // ------------------------------------------------------------
    logic sclk_rising;
    always_comb begin
        sclk_rising = sclk_sync & ~sclk_sync_d;
    end

    // ------------------------------------------------------------
    // Receiver state
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // Main receiver logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin                         // E0: reset
            bit_count  <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // Default: no valid pulse unless generated below
            valid <= 1'b0;

            if (cs_n_sync) begin                  // E1: chip not selected (idle)
                bit_count <= 3'd0;
                // data and shift_reg are left unchanged
            end else begin                         // cs_n active (low)
                if (sclk_rising) begin
                    if (bit_count < 3'd7) begin    // E2: collect bits 0‑6
                        shift_reg <= {shift_reg[6:0], mosi_sync};
                        bit_count <= bit_count + 3'd1;
                    end else begin                 // E3: seventh rising edge -> complete byte
                        data  <= {shift_reg[6:0], mosi_sync};
                        valid <= 1'b1;              // one‑cycle pulse
                        bit_count <= 3'd0;
                        shift_reg <= 8'd0;          // optional clear
                    end
                end
                // E4 is implicitly satisfied: valid stays 0 when none of the above
            end
        end
    end

endmodule
