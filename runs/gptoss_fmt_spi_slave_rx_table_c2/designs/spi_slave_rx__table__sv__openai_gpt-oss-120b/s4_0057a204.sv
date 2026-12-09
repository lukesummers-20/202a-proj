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
    // 2‑stage synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_sync0,   cs_sync1;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            cs_sync0   <= 1'b0;
            cs_sync1   <= 1'b0;
            mosi_sync0<= 1'b0;
            mosi_sync1<= 1'b0;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // ------------------------------------------------------------
    // Detect rising edge of synchronized sclk
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 & ~sclk_sync0;

    // ------------------------------------------------------------
    // Shift register, bit counter, output register
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count; // counts 0 … 7

    // Main state machine (no explicit enum needed)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid <= 1'b0;

            if (cs_sync1) begin                         // Chip select inactive
                bit_count <= 3'd0;                      // E1
                // data unchanged, valid already cleared
            end else begin                               // cs_n active (low)
                if (sclk_rising) begin
                    if (bit_count < 3'd7) begin          // E2
                        shift_reg <= {shift_reg[6:0], mosi_sync1};
                        bit_count <= bit_count + 1;
                    end else begin                       // E3, bit_count == 7
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;                    // one‑cycle pulse
                        bit_count <= 3'd0;
                        shift_reg <= 8'd0;               // optional clear
                    end
                end
                // else: no sclk edge, keep previous state (E4)
            end
        end
    end

endmodule
