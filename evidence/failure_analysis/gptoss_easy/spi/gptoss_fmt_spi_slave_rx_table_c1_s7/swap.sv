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
    // 2‑stage synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ------------------------------------------------------------
    // Edge detection and synchronized signals
    // ------------------------------------------------------------
    logic sclk_curr, sclk_prev;
    logic mosi_curr;
    logic cs_n_curr;
    logic sclk_rising;

    assign sclk_curr   = sclk_sync[1];
    assign sclk_prev   = sclk_sync[0];
    assign mosi_curr   = mosi_sync[1];
    assign cs_n_curr   = cs_n_sync[1];
    assign sclk_rising = ~sclk_curr & sclk_prev;   // rising edge of sclk

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    logic [2:0] bit_count;   // counts 0…7
    logic [7:0] shift_reg;

    // defaults for sequential block
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: no valid pulse unless generated below
            valid <= 1'b0;

            if (cs_n_curr) begin
                // Chip not selected – idle state
                bit_count <= 3'd0;
                // data unchanged, valid already 0
            end else if (sclk_rising) begin
                if (bit_count < 3'd7) begin
                    // Shift in next bit
                    shift_reg <= {shift_reg[6:0], mosi_curr};
                    bit_count <= bit_count + 1'b1;
                end else begin
                    // Last bit of the byte received
                    data      <= {shift_reg[6:0], mosi_curr};
                    valid     <= 1'b1;          // one‑clk‑cycle pulse
                    bit_count <= 3'd0;          // ready for next byte
                    // shift_reg can be left as‑is; it will be overwritten
                end
            end
            // otherwise: no activity, keep previous values
        end
    end

endmodule
