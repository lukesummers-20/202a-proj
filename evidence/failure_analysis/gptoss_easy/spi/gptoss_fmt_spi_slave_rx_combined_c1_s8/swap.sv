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
    // 2‑stage synchronizers for asynchronous signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11; // cs_n inactive (high) after reset
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // ------------------------------------------------------------
    // Edge detection (rising edge of synchronized sclk)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0];

    // ------------------------------------------------------------
    // Receiver registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0‑7
    logic       valid_reg;

    // combinational output assign
    assign valid = valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default: keep current values, valid cleared
            bit_cnt   <= bit_cnt;
            shift_reg <= shift_reg;
            data      <= data;
            valid_reg <= 1'b0;

            if (cs_n_sync[1]) begin
                // idle condition
                bit_cnt   <= 3'd0;
                // shift_reg retained
                // data retained
                // valid already 0
            end else if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // capture next bit
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 1;
                    // valid stays 0
                end else begin
                    // eighth bit captured: produce data and pulse valid
                    data      <= {shift_reg[6:0], mosi_sync[1]};
                    valid_reg <= 1'b1;
                    bit_cnt   <= 3'd0;
                    // shift_reg can be left unchanged
                end
            end
            // when no sclk edge, registers hold their values and valid is 0
        end
    end

endmodule
