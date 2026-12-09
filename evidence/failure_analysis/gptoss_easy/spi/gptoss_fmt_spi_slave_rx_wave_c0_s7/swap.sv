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
    // 1. Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_sync   <= 2'b11; // cs_n inactive (high)
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0],   cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // Edge detection (after synchronization)
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0];

    // Active‑low chip‑select interpreted after sync
    logic cs_active;
    assign cs_active = ~cs_sync[1];

    // ------------------------------------------------------------
    // 2. Reception logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;        // 0..7
    logic [7:0] shift_reg;      // holds bits while being received
    logic       capture_done;   // flags that a full byte has just been received
    logic       valid_reg;      // registered valid pulse
    logic [7:0] data_reg;       // registered output byte

    // Reset and main state machine
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt       <= 3'd0;
            shift_reg     <= 8'd0;
            capture_done  <= 1'b0;
            valid_reg     <= 1'b0;
            data_reg      <= 8'd0;
        end else begin
            // Default: clear pulse
            valid_reg <= 1'b0;

            // If chip‑select is inactive, discard any partial byte
            if (!cs_active) begin
                bit_cnt      <= 3'd0;
                capture_done <= 1'b0;
            end else begin
                // Generate valid and latch data one clock after completing a byte
                if (capture_done) begin
                    data_reg     <= shift_reg;
                    valid_reg    <= 1'b1;
                    capture_done <= 1'b0;
                end

                // Sample mosi on every rising edge of sclk while cs is active
                if (sclk_rising) begin
                    // Store the incoming bit (MSB first)
                    shift_reg[7 - bit_cnt] <= mosi_sync[1];

                    if (bit_cnt == 3'd7) begin
                        // Completed a byte
                        bit_cnt      <= 3'd0;
                        capture_done <= 1'b1;   // flag for next cycle
                    end else begin
                        bit_cnt <= bit_cnt + 1;
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------
    // 3. Output assignments
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
