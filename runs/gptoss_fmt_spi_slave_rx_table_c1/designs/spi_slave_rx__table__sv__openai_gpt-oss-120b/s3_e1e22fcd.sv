module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // ------------------------------------------------------------------------
    // 2‑stage synchronizers for async inputs
    // ------------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    // ------------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7
    logic       sclk_rising; // detected after sync

    // ------------------------------------------------------------------------
    // Synchronizer logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;
            cs_n_sync1 <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
        end
    end

    // Detect rising edge of synchronized sclk
    assign sclk_rising =  sclk_sync0 & ~sclk_sync1;

    // ------------------------------------------------------------------------
    // Main receive logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // E0: reset all state
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: valid low each cycle
            valid <= 1'b0;

            // E1: cs_n high (idle)
            if (cs_n_sync1) begin
                bit_count <= 3'd0;
                // data and shift_reg stay unchanged
            end
            // E2 / E3: cs_n low and sclk rising edge
            else if (sclk_rising) begin
                // Shift in the new bit (MSB first as per spec)
                shift_reg <= {shift_reg[6:0], mosi_sync0};

                if (bit_count == 3'd7) begin
                    // E3: last bit of the byte
                    data  <= {shift_reg[6:0], mosi_sync0};
                    valid <= 1'b1;          // one‑cycle pulse
                    bit_count <= 3'd0;    // start next byte
                end else begin
                    // E2: accumulate bits
                    bit_count <= bit_count + 3'd1;
                end
            end
            // E4: otherwise – keep existing state (valid already forced low)
        end
    end

endmodule
