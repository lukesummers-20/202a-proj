module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // -------------------------------------------------
    // 1. Synchronizers for the asynchronous SPI signals
    // -------------------------------------------------
    logic sclk_sync0, sclk_sync1, sclk_sync_prev;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0       <= 1'b0;
            sclk_sync1       <= 1'b0;
            sclk_sync_prev   <= 1'b0;
            mosi_sync0       <= 1'b0;
            mosi_sync1       <= 1'b0;
            cs_n_sync0       <= 1'b1;
            cs_n_sync1       <= 1'b1;
        end else begin
            // shift registers for synchronization
            sclk_sync_prev   <= sclk_sync1;
            sclk_sync0       <= sclk;
            sclk_sync1       <= sclk_sync0;

            mosi_sync0       <= mosi;
            mosi_sync1       <= mosi_sync0;

            cs_n_sync0       <= cs_n;
            cs_n_sync1       <= cs_n_sync0;
        end
    end

    // Detect a rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 & ~sclk_sync_prev;

    // -------------------------------------------------
    // 2. Receiver logic
    // -------------------------------------------------
    logic [2:0] bit_cnt;        // counts 0..7
    logic [7:0] shift_reg;      // shift register for the incoming byte

    // default assignments for combinational part (valid pulse generation)
    always_comb begin
        // nothing needed here; all logic is sequential
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync1) begin
            // Chip select inactive – idle state
            bit_cnt   <= 3'd0;
            valid     <= 1'b0;
            // data and shift_reg retain their values
        end else if (sclk_rising) begin
            if (bit_cnt < 3'd7) begin
                // Capture next bit
                shift_reg <= {shift_reg[6:0], mosi_sync1};
                bit_cnt   <= bit_cnt + 1'b1;
                valid     <= 1'b0;
            end else begin
                // Final bit of the byte
                data      <= {shift_reg[6:0], mosi_sync1};
                valid     <= 1'b1;           // one‑clk‑cycle pulse
                bit_cnt   <= 3'd0;
                // shift_reg will be reloaded on the next rising edge
            end
        end else begin
            // No relevant event; ensure valid is cleared
            valid <= 1'b0;
        end
    end

endmodule
