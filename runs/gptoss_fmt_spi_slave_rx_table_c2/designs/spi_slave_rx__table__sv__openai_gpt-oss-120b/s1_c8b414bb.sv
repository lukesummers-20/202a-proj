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
    // 1. Synchronizers for asynchronous inputs (2‑stage)
    // --------------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0,  mosi_sync_1;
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

    // --------------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge in the synchronized domain)
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_0 && !sclk_sync_1;

    // --------------------------------------------------------------------
    // 3. Main receive logic
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0..7

    // Default assignments for sequential block
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default pulse value
            valid <= 1'b0;

            if (cs_n_sync_1) begin                     // E1: chip not selected
                bit_count <= 3'd0;                     // idle, clear counter
                // data and shift_reg unchanged
            end else if (sclk_rising) begin            // sclk edge while selected
                if (bit_count < 3'd7) begin            // E2
                    shift_reg <= {shift_reg[6:0], mosi_sync_1};
                    bit_count <= bit_count + 1'b1;
                end else begin                         // E3 (bit_count == 7)
                    data  <= {shift_reg[6:0], mosi_sync_1};
                    valid <= 1'b1;                     // one‑cycle pulse
                    bit_count <= 3'd0;
                    // shift_reg may be left unchanged or cleared
                end
            end
            // E4 is implicit: valid stays 0, other registers hold value
        end
    end

endmodule
