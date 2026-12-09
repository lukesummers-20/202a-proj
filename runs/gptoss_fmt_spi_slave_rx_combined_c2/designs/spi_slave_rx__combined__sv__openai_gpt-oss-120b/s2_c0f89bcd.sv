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
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b1; // cs_n idle high
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ------------------------------------------------------------
    // Edge detection and active‑low chip‑select decoding
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_active; // 1 when cs_n is low (transfer active)

    assign sclk_rising =  sclk_sync[1] && !sclk_sync[0];
    assign cs_active   = !cs_n_sync[1];

    // ------------------------------------------------------------
    // Shift register, bit counter and output logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // counts 0‑7

    // Main sequential process
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'b0;
            bit_cnt   <= 3'd0;
            data      <= 8'b0;
            valid     <= 1'b0;
        end else if (!cs_active) begin          // cs_n high -> idle
            shift_reg <= 8'b0;
            bit_cnt   <= 3'd0;
            valid     <= 1'b0;
        end else begin                           // cs_n low -> transfer
            if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // collect bits 7 … 1
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 1;
                    valid     <= 1'b0;
                end else begin
                    // eighth bit completes the byte
                    data      <= {shift_reg[6:0], mosi_sync[1]};
                    valid     <= 1'b1;            // one‑cycle pulse
                    shift_reg <= 8'b0;
                    bit_cnt   <= 3'd0;
                end
            end else begin
                // No sclk edge – ensure valid is de‑asserted
                valid <= 1'b0;
            end
        end
    end

endmodule
