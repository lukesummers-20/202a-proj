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
    // 2‑stage synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // Previous stable value of sclk (after synchronizer) for edge detection
    logic       sclk_prev;

    // --------------------------------------------------------------------
    // Reception registers
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;        // counts 0‑7
    logic [7:0] data_reg;
    logic       valid_reg;

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // E0: synchronous reset
            sclk_sync   <= 2'b0;
            mosi_sync   <= 2'b0;
            cs_n_sync   <= 2'b0;
            sclk_prev   <= 1'b0;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
            data_reg    <= 8'd0;
            valid_reg   <= 1'b0;
        end else begin
            // ---- Synchronizers ------------------------------------------------
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];

            // ---- Default output values for this cycle -------------------------
            valid_reg <= 1'b0;                     // E4 default

            // ---- Evaluate events after synchronization -----------------------
            if (cs_n_sync[1]) begin
                // E1: chip not selected – idle state
                bit_cnt   <= 3'd0;
                // data_reg and shift_reg stay unchanged
            end else begin
                // Chip selected; look for a rising edge on sclk
                if (sclk_sync[1] && !sclk_prev) begin
                    // Rising edge detected
                    if (bit_cnt < 3'd7) begin
                        // E2: shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                        bit_cnt   <= bit_cnt + 1'b1;
                    end else begin
                        // E3: last bit of the byte
                        data_reg  <= {shift_reg[6:0], mosi_sync[1]};
                        valid_reg <= 1'b1;          // one‑cycle pulse
                        bit_cnt   <= 3'd0;          // start next byte
                        shift_reg <= 8'd0;          // clear shift register
                    end
                end
                // else: no edge – keep current state
            end

            // Update previous sclk for the next cycle
            sclk_prev <= sclk_sync[1];
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
