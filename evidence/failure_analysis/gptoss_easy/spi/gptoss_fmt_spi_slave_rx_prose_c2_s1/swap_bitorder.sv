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
    // 1. Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b1;   // cs_n inactive (high) after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection (rising edge of SCLK) and CS status
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0]; // 1 -> 0 transition detection

    logic cs_active; // asserted when chip select is low (active)
    assign cs_active = ~cs_n_sync[1];

    // ------------------------------------------------------------
    // 3. Reception shift register, bit counter, data output and valid pulse
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0..7

    // default assignments
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: valid low unless asserted below
            valid <= 1'b0;

            // When CS is not active, reset the bit counter
            if (!cs_active) begin
                bit_cnt <= 3'd0;
            end else if (sclk_rising) begin
                // Shift in the new MOSI bit (MSB‑first)
                shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                if (bit_cnt == 3'd7) begin
                    // Completed a byte
                    data  <= {shift_reg[6:0], mosi_sync[1]}; // new shifted value
                    valid <= 1'b1;                         // one‑cycle pulse
                    bit_cnt <= 3'd0;                       // start next byte
                end else begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end
        end
    end

endmodule
