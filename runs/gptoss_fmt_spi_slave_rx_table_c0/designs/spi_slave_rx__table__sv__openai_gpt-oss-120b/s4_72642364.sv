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
    // Synchronizers for async inputs (2‑stage)
    // -------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // Previous value of synchronized sclk for edge detection
    logic       sclk_prev;
    logic       sclk_rising;

    // Reception logic
    logic [2:0] bit_count;   // 0‑7
    logic [7:0] shift_reg;

    // -------------------------------------------------
    // Synchronization block
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync   <= 2'b00;
            mosi_sync   <= 2'b00;
            cs_n_sync   <= 2'b11;   // cs_n idle high after reset
            sclk_prev   <= 1'b0;
        end else begin
            // first stage
            sclk_sync[0] <= sclk;
            mosi_sync[0] <= mosi;
            cs_n_sync[0] <= cs_n;
            // second stage
            sclk_sync[1] <= sclk_sync[0];
            mosi_sync[1] <= mosi_sync[0];
            cs_n_sync[1] <= cs_n_sync[0];
            // capture previous synchronized sclk
            sclk_prev    <= sclk_sync[1];
        end
    end

    // -------------------------------------------------
    // Edge detection (combinational)
    // -------------------------------------------------
    always_comb begin
        sclk_rising = sclk_sync[1] && !sclk_prev;
    end

    // -------------------------------------------------
    // Main receive state machine (sequential)
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin               // E0
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_n_sync[1]) begin // E1 : cs_n high (idle)
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data holds previous value
        end else if (sclk_rising) begin   // cs_n low and sclk rising
            if (bit_count < 3'd7) begin   // E2
                shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                bit_count <= bit_count + 1'b1;
                valid     <= 1'b0;
            end else begin                // bit_count == 7 → E3
                data      <= {shift_reg[6:0], mosi_sync[1]};
                valid     <= 1'b1;
                bit_count <= 3'd0;
                shift_reg <= 8'd0;        // optional clear
            end
        end else begin                    // E4 : otherwise
            valid <= 1'b0;
            // other registers unchanged
        end
    end
endmodule
