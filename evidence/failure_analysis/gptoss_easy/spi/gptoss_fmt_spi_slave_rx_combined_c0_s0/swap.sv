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
    // Synchronizers for asynchronous SPI signals (2‑stage)
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // Shift register and bit counter
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0‑7

    // Edge detection of sclk (rising edge in clk domain)
    logic sclk_rising;

    // ------------------------------------------------------------
    // Sequential logic (clock domain)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        // --------- reset handling ----------
        if (!rst_n) begin
            data        <= 8'd0;
            valid       <= 1'b0;
            shift_reg   <= 8'd0;
            bit_cnt     <= 3'd0;
            sclk_sync   <= 2'b00;
            mosi_sync   <= 2'b00;
            cs_n_sync   <= 2'b11;   // idle high
        end
        else begin
            // ----- synchronizers -----
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];

            // ----- default valid (pulse) -----
            valid <= 1'b0;

            // ----- detect rising edge of synchronized sclk -----
            sclk_rising = !sclk_sync[1] && sclk_sync[0];

            // ----- main state machine -----
            if (cs_n_sync[1]) begin
                // Idle condition (cs_n high)
                bit_cnt <= 3'd0;
                // data and shift_reg remain unchanged
                // valid already cleared
            end
            else if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // Collect bits 7 down to 1
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 1;
                end
                else begin
                    // Last bit (bit 0) received
                    data  <= {shift_reg[6:0], mosi_sync[1]};
                    valid <= 1'b1;          // one‑cycle pulse
                    bit_cnt   <= 3'd0;      // ready for next byte
                    shift_reg <= 8'd0;      // optional clear
                end
            end
            // else: no sclk edge, keep current state (valid already 0)
        end
    end
endmodule
