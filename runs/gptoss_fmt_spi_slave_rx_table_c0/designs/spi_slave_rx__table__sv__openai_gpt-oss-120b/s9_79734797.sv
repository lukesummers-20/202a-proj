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
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    // --------------------------------------------------------------------
    // Edge detection for the synchronized SCLK
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_0 && !sclk_sync_1;

    // --------------------------------------------------------------------
    // Shift register and bit counter
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;

    // --------------------------------------------------------------------
    // Main sequential logic (synchronizers, state machine, output registers)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0 : reset
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1;             // CS idle high
            cs_n_sync_1 <= 1'b1;

            shift_reg   <= 8'b0;
            bit_count   <= 3'd0;

            data        <= 8'b0;
            valid       <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // 2‑stage synchronizers (capture first, then propagate)
            // ----------------------------------------------------------------
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;

            // ----------------------------------------------------------------
            // Default output: no valid pulse unless a byte completes
            // ----------------------------------------------------------------
            valid <= 1'b0;

            // ----------------------------------------------------------------
            // State machine derived from the event table
            // ----------------------------------------------------------------
            if (cs_n_sync_1) begin                         // E1 : CS inactive
                bit_count <= 3'd0;
                // data unchanged, valid already 0
            end else if (sclk_rising) begin                // CS active and SCLK rising
                if (bit_count < 3'd7) begin                // E2 : gathering bits 0‑6
                    shift_reg <= {shift_reg[6:0], mosi_sync_1};
                    bit_count <= bit_count + 3'd1;
                end else begin                             // E3 : 8th bit received
                    data  <= {shift_reg[6:0], mosi_sync_1};
                    valid <= 1'b1;                         // one‑cycle pulse
                    bit_count <= 3'd0;
                    shift_reg <= 8'b0;                     // optional clear
                end
            end
            // E4 : otherwise – valid stays low, other registers hold their values
        end
    end

endmodule
