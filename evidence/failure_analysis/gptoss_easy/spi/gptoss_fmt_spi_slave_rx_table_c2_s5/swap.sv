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
    // 2‑stage synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_sync0,   cs_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_sync0   <= 1'b1;   // cs inactive (high)
            cs_sync1   <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
        end
    end

    // Detect rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = ~sclk_sync1 & sclk_sync0;

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts received bits (0..7)
    logic [6:0] shift_reg;        // holds bits 7..1 while assembling a byte
    logic [7:0] data_reg;        // registered output data
    logic       valid_reg;       // registered output valid

    // Default output assignments
    assign data  = data_reg;
    assign valid = valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset all state
            bit_cnt   <= 3'd0;
            shift_reg <= 7'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // Default: no valid pulse unless generated below
            valid_reg <= 1'b0;

            // Idle condition: cs_n high → reset bit counter
            if (cs_sync1) begin
                bit_cnt <= 3'd0;
            end else begin
                // Active chip select
                if (sclk_rising) begin
                    if (bit_cnt < 3'd7) begin
                        // Store incoming bit at position 6‑bit_cnt
                        shift_reg[6 - bit_cnt] <= mosi_sync1;
                        bit_cnt <= bit_cnt + 1'b1;
                    end else begin
                        // Last (8th) bit received: form byte and pulse valid
                        data_reg  <= {shift_reg, mosi_sync1};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;
                    end
                end
            end
        end
    end

endmodule
