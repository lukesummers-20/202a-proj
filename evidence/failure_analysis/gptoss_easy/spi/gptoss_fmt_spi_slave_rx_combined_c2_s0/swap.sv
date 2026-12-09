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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // --------------------------------------------------------------------
    // Shift register, bit counter and edge detector
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;          // counts 0‑7
    logic       sclk_rising;      // rising edge of synchronized sclk

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous reset (active low)
            sclk_sync   <= 2'b00;
            mosi_sync   <= 2'b00;
            cs_n_sync   <= 2'b11; // cs_n inactive (high)
            shift_reg   <= 8'd0;
            data        <= 8'd0;
            bit_cnt     <= 3'd0;
            valid       <= 1'b0;
        end else begin
            // ----- 2‑stage synchronizers -----
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};

            // ----- Edge detection (after synchronizers) -----
            sclk_rising <= (!sclk_sync[1] && sclk_sync[0]);

            // ----- Main state machine -----
            if (cs_n_sync[1]) begin
                // Chip select inactive – idle state
                bit_cnt <= 3'd0;
                valid   <= 1'b0;
                // data retained, shift_reg optional reset
            end else if (sclk_rising) begin
                if (bit_cnt == 3'd7) begin
                    // Last bit of the byte
                    data  <= {shift_reg[6:0], mosi_sync[1]};
                    valid <= 1'b1;
                    bit_cnt <= 3'd0;
                    shift_reg <= 8'd0; // optional clear
                end else begin
                    // Accumulate bits
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 1'b1;
                    valid     <= 1'b0;
                end
            end else begin
                // No relevant event
                valid <= 1'b0;
                // data, shift_reg and bit_cnt hold their values
            end
        end
    end

endmodule
