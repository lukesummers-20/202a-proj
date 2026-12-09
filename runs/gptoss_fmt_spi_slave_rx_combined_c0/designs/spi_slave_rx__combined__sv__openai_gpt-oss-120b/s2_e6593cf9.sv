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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;   // sclk after 2‑stage sync
    logic sclk_sync_d;              // delayed version for edge detection
    logic mosi_sync0, mosi_sync1;   // synchronized mosi
    logic cs_n_sync0, cs_n_sync1;   // synchronized chip‑select

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            sclk_sync_d  <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;
            cs_n_sync1   <= 1'b1;
        end else begin
            // sclk synchronizer
            sclk_sync0   <= sclk;
            sclk_sync1   <= sclk_sync0;
            sclk_sync_d  <= sclk_sync1;   // one‑cycle delayed copy for edge detect

            // mosi synchronizer
            mosi_sync0   <= mosi;
            mosi_sync1   <= mosi_sync0;

            // cs_n synchronizer
            cs_n_sync0   <= cs_n;
            cs_n_sync1   <= cs_n_sync0;
        end
    end

    // --------------------------------------------------------------------
    // Detect rising edge of the synchronized sclk
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 && !sclk_sync_d;

    // --------------------------------------------------------------------
    // Receiver logic
    // --------------------------------------------------------------------
    logic [2:0] bit_count;          // counts 0‑7
    logic [7:0] shift_reg;         // shift register for incoming bits

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync1) begin               // chip select inactive
            bit_count <= 3'd0;
            valid     <= 1'b0;                        // E1
        end else if (sclk_rising) begin
            if (bit_count < 3'd7) begin                // E2
                shift_reg <= {shift_reg[6:0], mosi_sync1};
                bit_count <= bit_count + 1;
                valid     <= 1'b0;
            end else begin                            // bit_count == 7  →  E3
                data      <= {shift_reg[6:0], mosi_sync1};
                shift_reg <= 8'd0;
                bit_count <= 3'd0;
                valid     <= 1'b1;                    // one‑cycle pulse
            end
        end else begin                               // E4
            valid <= 1'b0;
        end
    end

endmodule
