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
    // 2‑stage synchronizers for async inputs
    // ------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    // Synchronized versions (second stage output)
    logic sclk_sync;
    logic mosi_sync;
    logic cs_n_sync;

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge)
    // ------------------------------------------------------------
    logic sclk_sync_d;          // delayed version of sclk_sync
    logic sclk_rising;          // one‑cycle pulse on rising edge

    // ------------------------------------------------------------
    // Receiver state
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;         // counts 0‑7

    // ------------------------------------------------------------
    // Sequential logic (including synchronizers and state machine)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset synchronizers
            sclk_sync_0   <= 1'b0;
            sclk_sync_1   <= 1'b0;
            mosi_sync_0   <= 1'b0;
            mosi_sync_1   <= 1'b0;
            cs_n_sync_0   <= 1'b1;
            cs_n_sync_1   <= 1'b1;

            sclk_sync     <= 1'b0;
            mosi_sync     <= 1'b0;
            cs_n_sync     <= 1'b1;

            // edge detector
            sclk_sync_d   <= 1'b0;
            sclk_rising   <= 1'b0;

            // receiver state
            shift_reg     <= 8'h00;
            bit_cnt       <= 3'd0;
            data          <= 8'h00;
            valid         <= 1'b0;
        end else begin
            // ---- synchronizers ----
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;

            // take second stage as the synchronized signal
            sclk_sync   <= sclk_sync_1;
            mosi_sync   <= mosi_sync_1;
            cs_n_sync   <= cs_n_sync_1;

            // ---- edge detection (using previous synchronized value) ----
            sclk_rising <= sclk_sync && !sclk_sync_d;
            sclk_sync_d <= sclk_sync;   // update delayed version

            // ---- receiver state machine ----
            if (cs_n_sync) begin
                // idle state: cs_n high
                bit_cnt <= 3'd0;
                valid   <= 1'b0;
            end else if (sclk_rising) begin
                // a valid SPI clock edge while cs_n is low
                if (bit_cnt == 3'd7) begin
                    // last bit of the byte
                    data  <= {shift_reg[6:0], mosi_sync};
                    valid <= 1'b1;            // one‑cycle pulse
                    bit_cnt <= 3'd0;
                    shift_reg <= 8'h00;       // optional clear
                end else begin
                    // shift in next bit
                    shift_reg <= {shift_reg[6:0], mosi_sync};
                    bit_cnt   <= bit_cnt + 1'b1;
                    valid     <= 1'b0;
                end
            end else begin
                // no SPI edge – ensure valid is low
                valid <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------
    // Combinational logic (edge detection output)
    // ------------------------------------------------------------
    // (already computed in the sequential block; kept here to satisfy style)
    always_comb begin
        // sclk_rising is already registered, nothing additional required
    end

endmodule
