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
    // 2‑stage synchronizers for async SPI signals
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
            cs_n_sync0 <= 1'b1; // cs_n idle high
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

    // Detect rising edge of the synchronized sclk
    logic sclk_rise;
    assign sclk_rise = !sclk_sync1 && sclk_sync0;

    // Active‑low chip‑select in the clk domain
    logic cs_n_active;
    assign cs_n_active = ~cs_n_sync1;

    // --------------------------------------------------------------------
    // Shift register, bit counter and output logic
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0‑7

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else if (cs_n_sync1) begin               // cs_n high → idle
            bit_cnt    <= 3'd0;
            valid      <= 1'b0;
            // data holds previous value
        end else if (sclk_rise) begin                // sclk rising edge while cs_n low
            if (bit_cnt < 3'd7) begin
                shift_reg <= {shift_reg[6:0], mosi_sync1};
                bit_cnt   <= bit_cnt + 1'b1;
                valid     <= 1'b0;
            end else begin                            // bit_cnt == 7 → last bit
                data   <= {shift_reg[6:0], mosi_sync1};
                valid  <= 1'b1;                       // one‑clk pulse
                bit_cnt <= 3'd0;
                shift_reg <= 8'd0;                   // optional clear
            end
        end else begin
            valid <= 1'b0;                            // ensure single‑cycle pulse
        end
    end

endmodule
