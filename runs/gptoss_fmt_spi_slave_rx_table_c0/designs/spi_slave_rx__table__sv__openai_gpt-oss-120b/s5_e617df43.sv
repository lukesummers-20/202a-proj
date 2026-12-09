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
    logic sclk_meta, sclk_sync, sclk_sync_d;
    logic mosi_meta, mosi_sync;
    logic cs_n_meta, cs_n_sync;

    // Synchronizer for sclk and edge detection
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_meta    <= 1'b0;
            sclk_sync    <= 1'b0;
            sclk_sync_d  <= 1'b0;
        end else begin
            sclk_meta    <= sclk;
            sclk_sync    <= sclk_meta;
            sclk_sync_d  <= sclk_sync;        // previous synchronized value
        end
    end

    // Synchronizer for mosi
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mosi_meta <= 1'b0;
            mosi_sync <= 1'b0;
        end else begin
            mosi_meta <= mosi;
            mosi_sync <= mosi_meta;
        end
    end

    // Synchronizer for cs_n
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs_n_meta <= 1'b1;   // inactive state
            cs_n_sync <= 1'b1;
        end else begin
            cs_n_meta <= cs_n;
            cs_n_sync <= cs_n_meta;
        end
    end

    // --------------------------------------------------------------------
    // Detect rising edge of the synchronized sclk
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync && !sclk_sync_d;

    // --------------------------------------------------------------------
    // Receive logic
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;          // counts 0‑7
    logic [7:0] data_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_count <= 3'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // Default: hold previous values, valid cleared each cycle
            shift_reg <= shift_reg;
            bit_count <= bit_count;
            data_reg  <= data_reg;
            valid_reg <= 1'b0;

            if (cs_n_sync) begin                     // Chip not selected
                bit_count <= 3'd0;                  // idle, reset count
                // data_reg unchanged, valid_reg already 0
            end else if (sclk_rising) begin         // Active and new bit
                if (bit_count < 3'd7) begin
                    shift_reg <= {shift_reg[6:0], mosi_sync};
                    bit_count <= bit_count + 1;
                end else begin                       // bit_count == 7, last bit
                    data_reg  <= {shift_reg[6:0], mosi_sync};
                    valid_reg <= 1'b1;              // one‑cycle pulse
                    bit_count <= 3'd0;
                    shift_reg <= 8'd0;               // optional clear
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
