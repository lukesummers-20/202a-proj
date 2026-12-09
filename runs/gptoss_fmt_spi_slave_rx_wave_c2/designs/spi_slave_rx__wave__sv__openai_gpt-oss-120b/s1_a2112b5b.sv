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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_sync0,   cs_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_sync0   <= 1'b1;   // cs_n idle high
            cs_sync1   <= 1'b1;
        end else begin
            // two‑stage synchronizers
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection (CPOL = 0, CPHA = 0 → capture on rising edge)
    // ------------------------------------------------------------
    wire sclk_rising   =  sclk_sync0 && !sclk_sync1;   // 0 → 1 transition
    wire cs_active     = ~cs_sync0;                    // low = active

    // ------------------------------------------------------------
    // 3. Receiver state (bit counter, shift register, output latch)
    // ------------------------------------------------------------
    logic [2:0]  bit_cnt;       // 0‑7
    logic [7:0]  shift_reg;
    logic [7:0]  data_reg;
    logic        valid_reg;

    always_ff @(posedge clk) begin
        // synchronous reset
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default: pulse de‑asserted each cycle
            valid_reg <= 1'b0;

            if (!cs_active) begin
                // Chip deselected – discard any partial byte
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else if (sclk_rising) begin
                // Shift in MOSI bit (MSB first)
                shift_reg <= {shift_reg[6:0], mosi_sync0};

                if (bit_cnt == 3'd7) begin
                    // Byte completed
                    data_reg  <= {shift_reg[6:0], mosi_sync0};
                    valid_reg <= 1'b1;          // one‑cycle pulse
                    bit_cnt   <= 3'd0;           // ready for next byte
                end else begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // 4. Output assignments
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
