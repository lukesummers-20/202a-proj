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
    // 1. Synchronize asynchronous inputs into clk domain (2‑stage flop)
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
            cs_n_sync0 <= 1'b1;   // idle high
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

    // --------------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge) in clk domain
    // --------------------------------------------------------------------
    logic sclk_rising;
    logic sclk_sync1_d;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync1_d <= 1'b0;
            sclk_rising   <= 1'b0;
        end else begin
            sclk_rising   <= sclk_sync1 & ~sclk_sync1_d;
            sclk_sync1_d  <= sclk_sync1;
        end
    end

    // --------------------------------------------------------------------
    // 3. Main receiver logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0..7
    logic [7:0] shift_reg;
    logic [7:0] shift_next;

    // default assignments
    assign shift_next = {shift_reg[6:0], mosi_sync1};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default pulse de‑asserted
            valid <= 1'b0;

            if (cs_n_sync1) begin
                // Chip select idle -> clear bit counter
                bit_cnt <= 3'd0;
            end else begin
                if (sclk_rising) begin
                    // Shift in new bit
                    shift_reg <= shift_next;

                    if (bit_cnt == 3'd7) begin
                        // Completed a byte
                        data  <= shift_next;   // capture the complete byte
                        valid <= 1'b1;         // one‑clk pulse
                        bit_cnt <= 3'd0;       // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end

endmodule
