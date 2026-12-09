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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    // Register the previous synchronized sclk to detect a rising edge
    logic sclk_sync_prev;

    // ------------------------------------------------------------
    // Shift register and bit counter
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;

    // ------------------------------------------------------------
    // Edge‑detect signal (combinational)
    // ------------------------------------------------------------
    logic sclk_rising;
    always_comb begin
        sclk_rising = sclk_sync1 && !sclk_sync_prev;
    end

    // ------------------------------------------------------------
    // Synchronizer logic (registered on clk)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0      <= 1'b0;
            sclk_sync1      <= 1'b0;
            mosi_sync0      <= 1'b0;
            mosi_sync1      <= 1'b0;
            cs_n_sync0      <= 1'b1;   // idle state
            cs_n_sync1      <= 1'b1;
            sclk_sync_prev  <= 1'b0;
        end else begin
            // sclk
            sclk_sync0      <= sclk;
            sclk_sync1      <= sclk_sync0;

            // mosi
            mosi_sync0      <= mosi;
            mosi_sync1      <= mosi_sync0;

            // cs_n
            cs_n_sync0      <= cs_n;
            cs_n_sync1      <= cs_n_sync0;

            // capture previous synchronized sclk
            sclk_sync_prev  <= sclk_sync1;
        end
    end

    // ------------------------------------------------------------
    // Main SPI‑slave receiver state machine
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin               // E0
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end
        else if (cs_n_sync1) begin      // E1: idle
            bit_cnt <= 3'd0;
            valid   <= 1'b0;
            // data and shift_reg hold their values
        end
        else if (sclk_rising) begin      // E2 / E3
            // Shift in the new MOSI bit
            shift_reg <= {shift_reg[6:0], mosi_sync1};

            if (bit_cnt == 3'd7) begin   // E3: last bit of the byte
                data  <= {shift_reg[6:0], mosi_sync1};
                valid <= 1'b1;
                bit_cnt <= 3'd0;
            end else begin               // E2: intermediate bits
                bit_cnt <= bit_cnt + 3'd1;
                valid   <= 1'b0;
            end
        end
        else begin                       // E4: no edge
            valid <= 1'b0;
        end
    end
endmodule
