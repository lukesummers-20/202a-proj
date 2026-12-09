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
    // 1. Synchronizers for async SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;
    logic       sclk_sync_d;
    logic       cs_n_sync_d;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync   <= 2'b0;
            mosi_sync   <= 2'b0;
            cs_n_sync   <= 2'b0;
            sclk_sync_d <= 1'b0;
            cs_n_sync_d <= 1'b0;
        end else begin
            // first stage
            sclk_sync[0] <= sclk;
            mosi_sync[0] <= mosi;
            cs_n_sync[0] <= cs_n;
            // second stage
            sclk_sync[1] <= sclk_sync[0];
            mosi_sync[1] <= mosi_sync[0];
            cs_n_sync[1] <= cs_n_sync[0];
            // store previous second‑stage values for edge detection
            sclk_sync_d   <= sclk_sync[1];
            cs_n_sync_d   <= cs_n_sync[1];
        end
    end

    // Edge detection (single‑cycle pulses)
    logic sclk_rising; assign sclk_rising = !sclk_sync[1] && sclk_sync_d;
    logic cs_active; assign cs_active = !cs_n_sync[1];               // chip select asserted (low)
    logic cs_rising; assign cs_rising = cs_n_sync[1] && !cs_n_sync_d; // cs_n goes high -> transaction end

    // --------------------------------------------------------------------
    // 2. Receive state
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0‑7
    logic [7:0] shift_reg;    // shift register building the byte
    logic       byte_done_flag;   // set when 8th bit has been shifted in (same cycle)
    logic       byte_done_flag_q; // delayed one cycle to line up with valid data

    // Main sequential process
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt          <= 3'd0;
            shift_reg        <= 8'd0;
            data             <= 8'd0;
            valid            <= 1'b0;
            byte_done_flag   <= 1'b0;
            byte_done_flag_q <= 1'b0;
        end else begin
            // Default de‑assert valid each cycle
            valid <= 1'b0;

            // Transaction end (cs_n rising) – clear counters / flags
            if (cs_rising) begin
                bit_cnt        <= 3'd0;
                shift_reg      <= 8'd0;
                byte_done_flag <= 1'b0;
            end

            // Sample MOSI on every rising edge of SCLK while CS is active
            if (cs_active && sclk_rising) begin
                // Shift in MSB‑first (new bit becomes bit7)
                shift_reg <= {mosi_sync[1], shift_reg[7:1]};

                if (bit_cnt == 3'd7) begin
                    // Completed a full byte
                    bit_cnt        <= 3'd0;
                    byte_done_flag <= 1'b1;
                end else begin
                    bit_cnt        <= bit_cnt + 1;
                    byte_done_flag <= 1'b0;
                end
            end else begin
                // Keep flag cleared unless it was set in the previous cycle
                if (!byte_done_flag_q) byte_done_flag <= 1'b0;
            end

            // Delay the flag to align with the shifted data
            byte_done_flag_q <= byte_done_flag;

            // Generate output when a complete byte is available
            if (byte_done_flag_q) begin
                data  <= shift_reg; // shift_reg now holds the received byte
                valid <= 1'b1;       // one‑clock‑cycle pulse
            end
        end
    end

endmodule
