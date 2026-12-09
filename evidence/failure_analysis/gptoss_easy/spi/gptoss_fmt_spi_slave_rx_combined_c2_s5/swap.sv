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

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;   // idle high
            cs_n_sync1   <= 1'b1;
        end else begin
            sclk_sync0   <= sclk;
            sclk_sync1   <= sclk_sync0;

            mosi_sync0   <= mosi;
            mosi_sync1   <= mosi_sync0;

            cs_n_sync0   <= cs_n;
            cs_n_sync1   <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // Edge / level detection in the clock domain
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_n_sync;
    logic mosi_sync;

    assign sclk_rising = !sclk_sync1 && sclk_sync0; // rising edge of sclk
    assign cs_n_sync   = cs_n_sync1;               // synchronized chip‑select
    assign mosi_sync   = mosi_sync1;                // synchronized data line

    // ------------------------------------------------------------
    // Receiver registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0..7
    logic [7:0] data_reg;
    logic       valid_reg;

    // ------------------------------------------------------------
    // Main receiver logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default: clear valid unless generated below
            valid_reg <= 1'b0;

            if (cs_n_sync) begin
                // Idle state – chip select inactive
                bit_cnt   <= 3'd0;
                // keep data_reg unchanged
            end else begin
                // Chip select active – data transfer
                if (sclk_rising) begin
                    if (bit_cnt < 3'd7) begin
                        // Shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync};
                        bit_cnt   <= bit_cnt + 3'd1;
                    end else begin
                        // Last bit of the byte received
                        data_reg  <= {shift_reg[6:0], mosi_sync};
                        valid_reg <= 1'b1;          // one‑cycle pulse
                        bit_cnt   <= 3'd0;          // prepare for next byte
                        shift_reg <= 8'd0;          // not required but clears
                    end
                end
                // If no sclk edge, just hold current values
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
