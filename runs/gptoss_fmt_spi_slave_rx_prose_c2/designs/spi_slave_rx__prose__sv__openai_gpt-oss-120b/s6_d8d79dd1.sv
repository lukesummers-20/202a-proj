module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // -------------------------
    // Synchronizers for async inputs
    // -------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b11;   // cs_n high (inactive) after reset
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // -------------------------
    // Edge detection and chip‑select status
    // -------------------------
    logic sclk_rising;
    logic cs_active;   // asserted when cs_n is low (active)

    always_comb begin
        sclk_rising =  sclk_sync[1] && !sclk_sync[0];   // rising edge in clk domain
        cs_active   = ~cs_n_sync[1];                    // low = active
    end

    // -------------------------
    // Receive shift register and bit counter
    // -------------------------
    logic [2:0] bit_cnt;      // counts 0..7
    logic [7:0] shift_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default de‑assert valid each cycle
            valid <= 1'b0;

            if (!cs_active) begin
                // Chip select high – idle state, clear counter
                bit_cnt <= 3'd0;
            end else begin
                // Chip select active – receive bits on SCLK rising edges
                if (sclk_rising) begin
                    // Shift in the new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                    if (bit_cnt == 3'd7) begin
                        // Last bit received: output byte and pulse valid
                        data  <= {shift_reg[6:0], mosi_sync[1]};
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;   // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1;
                    end
                end
            end
        end
    end

endmodule
