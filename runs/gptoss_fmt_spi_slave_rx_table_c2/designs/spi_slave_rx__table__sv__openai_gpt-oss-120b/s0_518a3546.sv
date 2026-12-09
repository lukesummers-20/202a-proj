module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // ----------- Synchronizers for async inputs -----------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1;   // idle high
            cs_n_sync1   <= 1'b1;
        end else begin
            sclk_sync0   <= sclk;
            sclk_sync1   <= sclk_sync0;
            mosi_sync0   <= mosi;
            mosi_sync1   <= mosi_sync0;
            cs_n_sync0   <= cs_n;
            cs_n_sync1   <= cs_n_sync0;
        end
    end

    // ----------- Edge and state detection -----------
    logic sclk_rising;
    assign sclk_rising = sclk_sync0 && !sclk_sync1;   // one‑cycle rising edge

    logic cs_active;
    assign cs_active = !cs_n_sync0;                 // chip select asserted (low)

    // ----------- Receiver registers ----------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // ----------- Main state machine ----------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (!cs_active) begin                     // CS asserted (active)
            if (sclk_rising) begin
                if (bit_count < 3'd7) begin                 // E2
                    shift_reg <= {shift_reg[6:0], mosi_sync0};
                    bit_count <= bit_count + 3'd1;
                    valid     <= 1'b0;
                end else begin                             // E3
                    data      <= {shift_reg[6:0], mosi_sync0};
                    valid     <= 1'b1;
                    bit_count <= 3'd0;
                    shift_reg <= 8'd0;
                end
            end else begin                                 // E4 (no edge)
                valid <= 1'b0;
            end
        end else begin                                      // E1: idle (CS high)
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data unchanged, shift_reg unchanged
        end
    end
endmodule
