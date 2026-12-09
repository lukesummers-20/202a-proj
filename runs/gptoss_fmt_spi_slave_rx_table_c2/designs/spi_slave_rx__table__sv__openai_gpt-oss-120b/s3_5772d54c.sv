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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // previous stable sclk value for edge detection
    logic       sclk_sync_d;

    // ------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------
    logic [2:0] bit_count;   // counts 0‑7
    logic [6:0] shift_reg;   // holds bits 7..1 while receiving

    // ------------------------------------------------------------
    // Edge detection: rising edge of the synchronized sclk
    // ------------------------------------------------------------
    logic sclk_rising;

    // ------------------------------------------------------------
    // Synchronizer logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync   <= 2'b0;
            mosi_sync   <= 2'b0;
            cs_n_sync   <= 2'b0;
            sclk_sync_d <= 1'b0;
        end else begin
            // two‑stage synchronizer for sclk
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            // two‑stage synchronizer for mosi
            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            // two‑stage synchronizer for cs_n
            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];

            // store previous stable sclk value
            sclk_sync_d <= sclk_sync[1];
        end
    end

    assign sclk_rising = sclk_sync[1] && !sclk_sync_d;

    // ------------------------------------------------------------
    // Main receive logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Event E0
            bit_count <= 3'd0;
            shift_reg <= 7'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync[1]) begin
            // Event E1 : chip not selected
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data and shift_reg are left unchanged
        end else if (sclk_rising) begin
            if (bit_count < 3'd7) begin
                // Event E2 : receive bits 7..1
                shift_reg <= {shift_reg[5:0], mosi_sync[1]};
                bit_count <= bit_count + 1;
                valid     <= 1'b0;
            end else begin
                // Event E3 : receive bit 0, produce byte and pulse
                data      <= {shift_reg, mosi_sync[1]};
                bit_count <= 3'd0;
                shift_reg <= 7'd0; // optional clear
                valid     <= 1'b1;
            end
        end else begin
            // Event E4 : default case, clear valid pulse
            valid <= 1'b0;
        end
    end

endmodule
