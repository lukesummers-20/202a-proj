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
    // 2‑stage synchronizers for async inputs
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;
    logic sclk_sync1_d; // previous stabilized sclk value

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;   // idle state
            cs_n_sync1   <= 1'b1;
            sclk_sync1_d <= 1'b0;
        end else begin
            sclk_sync0   <= sclk;
            sclk_sync1   <= sclk_sync0;
            mosi_sync0   <= mosi;
            mosi_sync1   <= mosi_sync0;
            cs_n_sync0   <= cs_n;
            cs_n_sync1   <= cs_n_sync0;
            sclk_sync1_d <= sclk_sync1; // capture previous value
        end
    end

    // ------------------------------------------------------------
    // Detect rising edge of the synchronized sclk
    // ------------------------------------------------------------
    logic sclk_rising;
    always_comb sclk_rising = sclk_sync1 && !sclk_sync1_d;

    // ------------------------------------------------------------
    // Receiver registers
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0‑7
    logic [7:0] shift_reg;

    // ------------------------------------------------------------
    // Main receiver FSM (no explicit state machine, just conditional logic)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt <= 3'd0;
            shift_reg <= 8'd0;
            data   <= 8'd0;
            valid  <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid <= 1'b0;

            if (cs_n_sync1) begin
                // Idle condition – clear bit counter, suppress valid
                bit_cnt <= 3'd0;
            end else begin
                if (sclk_rising) begin
                    if (bit_cnt < 3'd7) begin
                        // Capture next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_cnt   <= bit_cnt + 1'b1;
                    end else begin
                        // Last bit of the byte
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;          // one‑cycle pulse
                        bit_cnt <= 3'd0;
                    end
                end
            end
        end
    end

endmodule
