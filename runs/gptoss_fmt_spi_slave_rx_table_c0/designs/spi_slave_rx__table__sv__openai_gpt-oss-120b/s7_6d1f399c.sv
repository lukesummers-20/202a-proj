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
    // 2‑stage synchronizers for async signals
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_n_sync0, cs_n_sync1;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1; // cs_n idle high after sync
            cs_n_sync1 <= 1'b1;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // --------------------------------------------------------------------
    // Edge detection for sclk (rising edge)
    // --------------------------------------------------------------------
    logic sclk_sync_d;
    logic sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_sync_d <= 1'b0;
        else
            sclk_sync_d <= sclk_sync1;
    end

    assign sclk_rising =  sclk_sync1 & ~sclk_sync_d; // 1‑cycle pulse

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    logic [2:0] bit_count;          // counts 0‑7
    logic [6:0] shift_reg;         // holds first 7 bits

    // combinational next‑state logic
    logic [2:0] bit_count_next;
    logic [6:0] shift_reg_next;
    logic [7:0] data_next;
    logic       valid_next;

    always_comb begin
        // default: hold current values
        bit_count_next = bit_count;
        shift_reg_next = shift_reg;
        data_next      = data;
        valid_next     = 1'b0;

        if (cs_n_sync1) begin                     // chip not selected
            bit_count_next = 3'd0;
            valid_next     = 1'b0;
        end else if (sclk_rising) begin
            if (bit_count == 3'd7) begin          // last bit of the byte
                data_next  = {shift_reg, mosi_sync1};
                valid_next = 1'b1;                // one‑cycle pulse
                bit_count_next = 3'd0;
                // shift_reg can be left unchanged; it will be reloaded on next byte
            end else begin                        // collecting bits 0‑6
                shift_reg_next = {shift_reg[5:0], mosi_sync1};
                bit_count_next = bit_count + 1'b1;
                // valid stays 0
            end
        end else begin
            valid_next = 1'b0;                    // E4
        end
    end

    // sequential register update
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 7'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            bit_count <= bit_count_next;
            shift_reg <= shift_reg_next;
            data      <= data_next;
            valid     <= valid_next;
        end
    end

endmodule
