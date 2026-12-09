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
            cs_n_sync0 <= 1'b1;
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
    // Edge detection and stable signals
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_n_sync;
    assign cs_n_sync  = cs_n_sync1;               // stable chip‑select
    assign sclk_rising = !sclk_sync1 && sclk_sync0; // rising edge of SCLK

    // ------------------------------------------------------------
    // Receiver state
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;          // counts 0…7
    logic       valid_reg;       // internal pulse register

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid_reg <= 1'b0;

            if (cs_n_sync) begin
                // Idle – clear bit counter (E1)
                bit_cnt <= 3'd0;
            end else begin
                if (sclk_rising) begin
                    if (bit_cnt < 3'd7) begin
                        // Shift in next bit (E2)
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_cnt   <= bit_cnt + 1;
                    end else begin
                        // Last bit of the byte (E3)
                        data      <= {shift_reg[6:0], mosi_sync1};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0; // optional clear for next byte
                    end
                end
            end
        end
    end

    assign valid = valid_reg;

endmodule
