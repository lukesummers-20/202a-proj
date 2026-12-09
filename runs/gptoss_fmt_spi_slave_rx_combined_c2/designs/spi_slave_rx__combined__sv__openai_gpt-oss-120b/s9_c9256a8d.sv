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
    // 2‑stage synchronizers for async inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_sync[0]   <= cs_n;
            cs_sync[1]   <= cs_sync[0];
        end
    end

    // --------------------------------------------------------------------
    // Edge detection and chip‑select status (after synchronization)
    // --------------------------------------------------------------------
    logic sclk_rising;
    logic cs_active;          // 1 when cs_n is low (active)

    assign sclk_rising =  sclk_sync[0] && !sclk_sync[1];
    assign cs_active   = !cs_sync[1];

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] shift_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: no valid pulse this cycle
            valid <= 1'b0;

            if (cs_active) begin
                if (sclk_rising) begin
                    if (bit_cnt == 3'd7) begin
                        // Last bit of the byte
                        data      <= {shift_reg[6:0], mosi_sync[0]};
                        valid     <= 1'b1;
                        shift_reg <= 8'd0;
                        bit_cnt   <= 3'd0;
                    end else begin
                        // Shift in the next bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                        bit_cnt   <= bit_cnt + 1;
                    end
                end
            end else begin
                // Idle state – clear counters, keep previous data
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end
endmodule
