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
    // 2‑stage synchronizers for all asynchronous inputs
    // ------------------------------------------------------------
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

    // Detect a rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[0] && !sclk_sync[1];

    // ------------------------------------------------------------
    // Shift register, bit counter, and output handling
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0 … 7

    // Default assignments for combinational outputs
    // (valid is generated only inside the sequential block)
    assign valid = 1'b0;   // will be overridden in the sequential block

    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: keep valid low unless asserted below
            valid <= 1'b0;

            if (cs_n_sync[0]) begin           // E1 : chip not selected (idle)
                bit_cnt <= 3'd0;
                // data unchanged, shift_reg unchanged, valid already 0
            end else if (sclk_rising) begin    // E2 / E3 : capture bits
                if (bit_cnt < 3'd7) begin      // E2
                    shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                    bit_cnt   <= bit_cnt + 1'b1;
                end else begin                 // E3 : last bit of a byte
                    data  <= {shift_reg[6:0], mosi_sync[0]};
                    valid <= 1'b1;              // one‑clk pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;          // optional clear
                end
            end
            // E4 is implicitly covered: valid stays 0, other regs unchanged
        end
    end

endmodule
