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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // cs_n high (inactive) after reset
        end else begin
            // stage 1
            sclk_sync[0] <= sclk;
            mosi_sync[0] <= mosi;
            cs_n_sync[0] <= cs_n;
            // stage 2
            sclk_sync[1] <= sclk_sync[0];
            mosi_sync[1] <= mosi_sync[0];
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // ------------------------------------------------------------
    // Edge detection and state signals
    // ------------------------------------------------------------
    logic sclk_rising;          // rising edge of synchronized sclk
    logic cs_active;            // cs_n asserted (low)

    assign sclk_rising =  !sclk_sync[0] && sclk_sync[1];
    assign cs_active   = !cs_n_sync[0];   // 1 when chip select is low

    // ------------------------------------------------------------
    // Reception logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;        // counts 0‑7

    // default assignments for combinational outputs
    // (valid is forced low each cycle unless set below)
    always_comb begin
        valid = 1'b0;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: keep valid low
            valid <= 1'b0;

            if (cs_n_sync[0]) begin
                // Chip select high → idle state
                bit_cnt <= 3'd0;
            end else if (sclk_rising) begin
                // Capture a bit on each rising edge of sclk while CS is low
                if (bit_cnt < 3'd7) begin
                    shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                    bit_cnt   <= bit_cnt + 1;
                end else begin // bit_cnt == 7, last bit of the byte
                    data  <= {shift_reg[6:0], mosi_sync[0]};
                    valid <= 1'b1;          // one‑cycle pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;      // optional clear
                end
            end
            // otherwise retain current values
        end
    end
endmodule
