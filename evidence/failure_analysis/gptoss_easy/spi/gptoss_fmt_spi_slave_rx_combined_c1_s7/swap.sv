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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;   // cs_n idle high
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

    // ------------------------------------------------------------
    // Detect a rising edge of the synchronized SCLK
    // ------------------------------------------------------------
    logic sclk_rise;
    assign sclk_rise = ~sclk_sync1 & sclk_sync0;

    // ------------------------------------------------------------
    // Shift register, bit counter and output logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;        // counts 0..7
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default: no valid pulse this cycle
            valid_reg <= 1'b0;

            if (cs_n_sync1) begin
                // CS inactive – idle state
                bit_cnt <= 3'd0;
                // data holds its previous value
            end else begin
                // CS active – receive bits
                if (sclk_rise) begin
                    // shift in the new MOSI bit
                    shift_reg <= {shift_reg[6:0], mosi_sync1};

                    if (bit_cnt == 3'd7) begin
                        // eighth bit received: produce data and valid pulse
                        data      <= {shift_reg[6:0], mosi_sync1};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;   // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end

    assign valid = valid_reg;

endmodule
