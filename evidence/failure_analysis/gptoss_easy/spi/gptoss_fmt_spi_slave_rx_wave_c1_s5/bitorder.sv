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
    // 1. Synchronizers for the asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        // sclk synchronizer
        sclk_sync[0] <= sclk;
        sclk_sync[1] <= sclk_sync[0];

        // cs_n synchronizer
        cs_n_sync[0] <= cs_n;
        cs_n_sync[1] <= cs_n_sync[0];

        // mosi synchronizer
        mosi_sync[0] <= mosi;
        mosi_sync[1] <= mosi_sync[0];
    end

    // --------------------------------------------------------------------
    // 2. Edge detection (using synchronized versions)
    // --------------------------------------------------------------------
    logic sclk_rising;
    logic cs_n_falling;
    logic cs_n_rising;

    assign sclk_rising   =  sclk_sync[1] && !sclk_sync[0];
    assign cs_n_falling  = !cs_n_sync[1] &&  cs_n_sync[0];
    assign cs_n_rising   =  cs_n_sync[1] && !cs_n_sync[0];

    // --------------------------------------------------------------------
    // 3. Receive logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;            // counts 0..7 within a byte
    logic [7:0] shift_reg;          // shift register for incoming bits
    logic [7:0] data_reg;            // registered output data
    logic       valid_reg;          // registered valid pulse

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
        end else begin
            // Default: no pulse unless generated later
            valid_reg <= 1'b0;

            // Handle chip‑select transitions (start/end of a transaction)
            if (cs_n_falling) begin
                // Beginning of a new transfer
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else if (cs_n_rising) begin
                // End of transfer – discard any partial byte
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else if (!cs_n_sync[1]) begin
                // cs_n is asserted (low) – normal receiving mode
                if (sclk_rising) begin
                    // Form the new shifted value (MSB‑first)
                    logic [7:0] shifted;
                    shifted = {shift_reg[6:0], mosi_sync[1]};

                    shift_reg <= shifted;

                    if (bit_cnt == 3'd7) begin
                        // Byte complete
                        data_reg  <= shifted;
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;   // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
                // If no sclk edge, keep counting unchanged
            end
            // When cs_n is high and no transition, keep registers unchanged
        end
    end

    // --------------------------------------------------------------------
    // 4. Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
