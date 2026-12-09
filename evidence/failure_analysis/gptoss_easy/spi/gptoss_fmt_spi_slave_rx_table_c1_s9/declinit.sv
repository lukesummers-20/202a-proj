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
    // 2‑stage synchronizers for the asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b0;
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // Current synchronized values
    logic sclk_s; assign sclk_s = sclk_sync[1];
    logic cs_n_s; assign cs_n_s = cs_n_sync[1];
    logic mosi_s; assign mosi_s = mosi_sync[1];

    // Detect rising edge of the synchronized SPI clock
    logic sclk_rise;
    assign sclk_rise = sclk_sync[1] && !sclk_sync[0];

    // --------------------------------------------------------------------
    // Reception registers
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [6:0] shift_reg;        // holds bits 7‑1 while receiving

    logic [7:0] data_reg;        // output data register
    logic       valid_reg;       // output valid pulse

    // --------------------------------------------------------------------
    // Sequential logic (all state updates on rising edge of clk)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 7'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // Default: no valid pulse
            valid_reg <= 1'b0;

            if (cs_n_s) begin                     // Chip not selected (E1)
                bit_cnt   <= 3'd0;
                // data_reg unchanged
                // shift_reg unchanged
            end else begin                         // cs_n active low
                if (sclk_rise) begin               // Rising edge of sclk (E2/E3)
                    if (bit_cnt < 3'd7) begin      // Still gathering bits
                        shift_reg <= {shift_reg[5:0], mosi_s};
                        bit_cnt   <= bit_cnt + 1'b1;
                    end else begin                 // Last bit received (E3)
                        data_reg  <= {shift_reg[6:0], mosi_s};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;
                    end
                end
                // No edge: retain current state (E4)
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
