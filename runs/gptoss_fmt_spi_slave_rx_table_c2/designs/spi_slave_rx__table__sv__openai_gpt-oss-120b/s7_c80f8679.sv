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
    // 2‑stage synchronizers for async signals
    // -------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        // sclk
        sclk_sync0 <= sclk;
        sclk_sync1 <= sclk_sync0;
        // mosi
        mosi_sync0 <= mosi;
        mosi_sync1 <= mosi_sync0;
        // cs_n
        cs_n_sync0 <= cs_n;
        cs_n_sync1 <= cs_n_sync0;
    end

    // Detect a rising edge on the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = sclk_sync0 & ~sclk_sync1;

    // -------------------------------------------------
    // Receiver registers
    // -------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0‑7

    // -------------------------------------------------
    // Main receiver logic (synchronous to clk)
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Event E0
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: no pulse unless explicitly generated
            valid <= 1'b0;

            if (cs_n_sync0) begin
                // Event E1 : chip deselected (idle)
                bit_cnt <= 3'd0;
                // data unchanged, shift_reg unchanged
            end else begin
                // Chip selected
                if (sclk_rising) begin
                    if (bit_cnt == 3'd7) begin
                        // Event E3 : last bit of a byte
                        data  <= {shift_reg[6:0], mosi_sync0};
                        valid <= 1'b1;               // one‑clk pulse
                        bit_cnt <= 3'd0;
                        shift_reg <= 8'd0;            // optional clear
                    end else begin
                        // Event E2 : shift in a bit
                        shift_reg <= {shift_reg[6:0], mosi_sync0};
                        bit_cnt   <= bit_cnt + 3'd1;
                    end
                end
                // Event E4 (otherwise) : valid already forced 0 above
            end
        end
    end
endmodule
