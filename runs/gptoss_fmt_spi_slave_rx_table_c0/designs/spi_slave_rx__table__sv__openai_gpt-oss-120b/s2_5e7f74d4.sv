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
    logic sclk_meta, sclk_sync, sclk_sync_d;
    logic mosi_meta, mosi_sync;
    logic cs_n_meta, cs_n_sync;

    // Edge detection for the synchronized SPI clock
    logic sclk_rising;

    // Shift register for the first 7 bits and a bit counter
    logic [6:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // --------------------------------------------------------------------
    // Sequential logic : synchronizers, edge detection and state machine
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin               // E0 : synchronous reset
            // synchronizer registers
            sclk_meta   <= 1'b0;
            sclk_sync   <= 1'b0;
            sclk_sync_d <= 1'b0;

            mosi_meta   <= 1'b0;
            mosi_sync   <= 1'b0;

            cs_n_meta   <= 1'b1;       // default inactive
            cs_n_sync   <= 1'b1;

            // data path
            shift_reg   <= 7'd0;
            bit_count   <= 3'd0;
            data        <= 8'd0;
            valid       <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // 2‑stage synchronizers
            // ----------------------------------------------------------------
            sclk_meta <= sclk;
            sclk_sync <= sclk_meta;

            mosi_meta <= mosi;
            mosi_sync <= mosi_meta;

            cs_n_meta <= cs_n;
            cs_n_sync <= cs_n_meta;

            // ----------------------------------------------------------------
            // Edge detection (rising edge of synchronized sclk)
            // ----------------------------------------------------------------
            sclk_rising   <= sclk_sync && !sclk_sync_d;
            sclk_sync_d  <= sclk_sync;          // update previous value

            // ----------------------------------------------------------------
            // Default output for this cycle (E4)
            // ----------------------------------------------------------------
            valid <= 1'b0;

            // ----------------------------------------------------------------
            // State handling according to the specification
            // ----------------------------------------------------------------
            if (cs_n_sync) begin                 // E1 : chip not selected
                bit_count <= 3'd0;              // idle, clear bit counter
                // data and shift_reg are left unchanged
            end else if (sclk_rising) begin      // sclk edge while chip selected
                if (bit_count < 3'd7) begin      // E2
                    shift_reg <= {shift_reg[5:0], mosi_sync};
                    bit_count <= bit_count + 1;
                end else begin                    // bit_count == 7 → E3
                    data   <= {shift_reg, mosi_sync};
                    valid  <= 1'b1;               // one‑cycle pulse
                    bit_count <= 3'd0;
                    shift_reg <= 7'd0;            // optional clearing
                end
            end
            // otherwise (no sclk edge) E4 already applied
        end
    end
endmodule
