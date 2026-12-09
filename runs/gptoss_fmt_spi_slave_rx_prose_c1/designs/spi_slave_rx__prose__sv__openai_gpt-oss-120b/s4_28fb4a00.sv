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
    // Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_n_sync0, cs_n_sync1;
    logic mosi_sync0, mosi_sync1;

    // Bit counter (0‑7) and byte register
    logic [2:0] bit_cnt;
    logic [7:0] byte_reg;

    // Pulse indicating a complete byte has been captured
    logic byte_done, byte_done_next;

    // Edge detection (rising edge of sclk in clk domain)
    logic sclk_rise;

    // --------------------------------------------------------------------
    // Combinational logic
    // --------------------------------------------------------------------
    assign sclk_rise = sclk_sync1 && !sclk_sync0;

    // Determine if this cycle finishes a byte
    always_comb begin
        byte_done_next = 1'b0;
        if (!cs_n_sync1 && sclk_rise && (bit_cnt == 3'd7))
            byte_done_next = 1'b1;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset synchronizers
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;
            cs_n_sync1   <= 1'b1;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;

            // Reset receiver state
            bit_cnt      <= 3'd0;
            byte_reg     <= 8'd0;
            data         <= 8'd0;
            valid        <= 1'b0;
            byte_done    <= 1'b0;
        end else begin
            // ------------------------------------------------------------
            // Input synchronizers
            // ------------------------------------------------------------
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            // ------------------------------------------------------------
            // Default output
            // ------------------------------------------------------------
            valid <= 1'b0;

            // ------------------------------------------------------------
            // Receiver operation
            // ------------------------------------------------------------
            if (cs_n_sync1) begin
                // Chip select inactive – idle state
                bit_cnt   <= 3'd0;
            end else begin
                // Chip select active – capture on each sclk rising edge
                if (sclk_rise) begin
                    // Store sampled bit in the correct position (MSB first)
                    case (bit_cnt)
                        3'd0: byte_reg[7] <= mosi_sync1;
                        3'd1: byte_reg[6] <= mosi_sync1;
                        3'd2: byte_reg[5] <= mosi_sync1;
                        3'd3: byte_reg[4] <= mosi_sync1;
                        3'd4: byte_reg[3] <= mosi_sync1;
                        3'd5: byte_reg[2] <= mosi_sync1;
                        3'd6: byte_reg[1] <= mosi_sync1;
                        3'd7: byte_reg[0] <= mosi_sync1;
                    endcase

                    // Advance or wrap the bit counter
                    if (bit_cnt == 3'd7)
                        bit_cnt <= 3'd0;
                    else
                        bit_cnt <= bit_cnt + 3'd1;
                end
            end

            // ------------------------------------------------------------
            // Byte‑completion handling (one‑cycle pulse)
            // ------------------------------------------------------------
            byte_done <= byte_done_next;

            if (byte_done) begin
                data  <= byte_reg;
                valid <= 1'b1;
            end
        end
    end
endmodule
