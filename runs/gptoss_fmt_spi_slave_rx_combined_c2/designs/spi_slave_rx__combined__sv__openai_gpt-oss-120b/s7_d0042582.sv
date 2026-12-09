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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // -------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b11; // cs_n high (idle) after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_sync   <= {cs_sync[0],   cs_n};
        end
    end

    // -------------------------------------------------
    // Edge detection for the synchronized SPI clock
    // -------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[0] && !sclk_sync[1]; // current high, previous low

    // -------------------------------------------------
    // Shift register, bit counter and output logic
    // -------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count; // 0..7

    // default output values
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (cs_sync[0]) begin
            // Chip select high – idle state
            bit_count <= 3'd0;
            valid     <= 1'b0;
        end else if (sclk_rising) begin
            if (bit_count < 3'd7) begin
                // Collect bits 7 .. 1
                shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                bit_count <= bit_count + 1'b1;
                valid     <= 1'b0;
            end else begin
                // 8th bit received – form byte, assert valid
                data      <= {shift_reg[6:0], mosi_sync[0]};
                valid     <= 1'b1;
                shift_reg <= 8'd0; // optional clear
                bit_count <= 3'd0;
            end
        end else begin
            // No relevant event – ensure single‑cycle pulse
            valid <= 1'b0;
        end
    end

endmodule
