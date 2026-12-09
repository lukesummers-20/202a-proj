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
    // Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic cs_n_sync_0, cs_n_sync_1;
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;

    always_ff @(posedge clk) begin
        // cs_n synchronizer
        cs_n_sync_0 <= cs_n;
        cs_n_sync_1 <= cs_n_sync_0;

        // sclk synchronizer
        sclk_sync_0 <= sclk;
        sclk_sync_1 <= sclk_sync_0;

        // mosi synchronizer
        mosi_sync_0 <= mosi;
        mosi_sync_1 <= mosi_sync_0;
    end

    // ------------------------------------------------------------
    // Edge detection (after synchronization)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync_1 && !sclk_sync_0;   // one‑cycle pulse on rising edge

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;          // counts bits 0‑7
    logic       cs_active;       // CS asserted (active low)

    // ------------------------------------------------------------
    // Main state machine (sequential)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // default assignments
        valid <= 1'b0;

        // synchronous reset (active‑low)
        if (!rst_n) begin
            data       <= 8'd0;
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            cs_active  <= 1'b0;
        end else begin
            // derive active‑low chip‑select after synchronization
            cs_active <= ~cs_n_sync_1;

            if (!cs_active) begin
                // CS high – discard any partial byte
                shift_reg <= 8'd0;
                bit_cnt   <= 3'd0;
            end else begin
                // CS asserted – sample on SPI clock rising edges
                if (sclk_rising) begin
                    // shift in the new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync_1};

                    if (bit_cnt == 3'd7) begin
                        // Full byte received
                        data  <= {shift_reg[6:0], mosi_sync_1}; // byte assembled
                        valid <= 1'b1;                         // one‑cycle pulse
                        // Prepare for next byte
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end
endmodule
