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
    logic mosi_sync0 , mosi_sync1 ;
    logic cs_n_sync0 , cs_n_sync1 ;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0  <= 1'b0;
            mosi_sync1  <= 1'b0;
            cs_n_sync0  <= 1'b1;   // idle high
            cs_n_sync1  <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0  <= mosi;
            mosi_sync1  <= mosi_sync0;

            cs_n_sync0  <= cs_n;
            cs_n_sync1  <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // Detect rising edge of the synchronized sclk
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = !sclk_sync1 && sclk_sync0;

    // ------------------------------------------------------------
    // Receiver state
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // ------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data       <= 8'd0;
            valid      <= 1'b0;
            shift_reg  <= 8'd0;
            bit_count  <= 3'd0;
        end else begin
            // Default: de‑assert valid each cycle
            valid <= 1'b0;

            // Handle idle condition (cs_n high)
            if (cs_n_sync1) begin
                bit_count <= 3'd0;
                // data holds its previous value
                // valid already cleared
            end else begin
                // Active transfer when cs_n is low
                if (sclk_rising) begin
                    if (bit_count < 3'd7) begin
                        // Shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_count <= bit_count + 1'b1;
                    end else begin
                        // Last bit received – form byte, pulse valid
                        data   <= {shift_reg[6:0], mosi_sync1};
                        valid  <= 1'b1;
                        bit_count <= 3'd0;
                        // shift_reg can be left unchanged or cleared
                    end
                end
                // If no sclk edge, keep current state
            end
        end
    end
endmodule
