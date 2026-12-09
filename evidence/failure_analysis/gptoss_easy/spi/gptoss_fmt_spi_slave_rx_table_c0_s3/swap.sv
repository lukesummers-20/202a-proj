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
    // Synchronizers for asynchronous inputs (2‑stage)
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        sclk_sync[0] <= sclk;
        sclk_sync[1] <= sclk_sync[0];

        mosi_sync[0] <= mosi;
        mosi_sync[1] <= mosi_sync[0];

        cs_n_sync[0] <= cs_n;
        cs_n_sync[1] <= cs_n_sync[0];
    end

    // ------------------------------------------------------------
    // Combinational view of synchronized signals
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_n_deb;
    logic mosi_deb;

    always_comb begin
        sclk_rising =  !sclk_sync[1] && sclk_sync[0]; // rising edge after sync
        cs_n_deb    =  cs_n_sync[1];                  // stable version of cs_n
        mosi_deb    =  mosi_sync[1];                  // stable version of mosi
    end

    // ------------------------------------------------------------
    // Reception registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0..7

    // ------------------------------------------------------------
    // Main state machine (purely sequential)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0: reset
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: no pulse unless generated below
            valid <= 1'b0;

            if (cs_n_deb) begin               // E1: chip deselected (idle)
                bit_cnt <= 3'd0;
                // data remains unchanged
                // shift_reg can be left untouched
            end else if (sclk_rising) begin   // SPI clock edge while selected
                if (bit_cnt == 3'd7) begin     // E3: last bit of a byte
                    data  <= {shift_reg[6:0], mosi_deb};
                    valid <= 1'b1;              // one‑cycle pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;         // optional clear
                end else begin                 // E2: collect bits 0‑6
                    shift_reg <= {shift_reg[6:0], mosi_deb};
                    bit_cnt   <= bit_cnt + 1;
                end
            end
            // E4 is implicit: valid already forced to 0 above
        end
    end

endmodule
