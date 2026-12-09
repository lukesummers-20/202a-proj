module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // -----------------------------------------------------------------
    // 2‑stage synchronizers for asynchronous SPI signals
    // -----------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1;   // idle high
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

    // -----------------------------------------------------------------
    // Edge detection for the synchronized SPI clock
    // -----------------------------------------------------------------
    logic sclk_rising;
    always_comb sclk_rising = !sclk_sync_1 && sclk_sync_0;

    // -----------------------------------------------------------------
    // Reception logic
    // -----------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // Main sequential process
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // E0: reset
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync_1) begin
            // E1: chip select inactive – idle state
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data holds its previous value
        end else if (sclk_rising) begin
            // SPI clock rising edge while chip select is active
            if (bit_count < 3'd7) begin
                // E2: shift in a bit, still assembling a byte
                shift_reg <= {shift_reg[6:0], mosi_sync_1};
                bit_count <= bit_count + 1'b1;
                valid     <= 1'b0;
            end else begin
                // E3: last bit of the byte received
                data      <= {shift_reg[6:0], mosi_sync_1};
                shift_reg <= 8'd0;          // optional clear
                bit_count <= 3'd0;
                valid     <= 1'b1;          // one‑cycle pulse
            end
        end else begin
            // E4: no relevant event
            valid <= 1'b0;
        end
    end
endmodule
