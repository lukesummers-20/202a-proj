module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one‑clk‑cycle pulse when data is updated
);

    // --------------------------------------------------------------------
    // 2‑stage synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_sync   <= 2'b11;          // cs_n idle high
        end else begin
            // shift synchronizer stages
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_sync[0]   <= cs_n;
            cs_sync[1]   <= cs_sync[0];
        end
    end

    // --------------------------------------------------------------------
    // Edge detection and synchronized signals
    // --------------------------------------------------------------------
    logic        sclk_rising;
    logic        cs_n_sync;
    logic        mosi_syncd;

    assign sclk_rising =  ~sclk_sync[1] & sclk_sync[0]; // rising edge in clk domain
    assign cs_n_sync    =  cs_sync[1];                 // synchronized chip‑select
    assign mosi_syncd   =  mosi_sync[1];                // synchronized MOSI

    // --------------------------------------------------------------------
    // Receiver state
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] shift_reg;    // shifting incoming bits

    // default output values on reset
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: valid de‑asserted each cycle
            valid <= 1'b0;

            if (cs_n_sync) begin
                // Idle when chip‑select is high
                bit_cnt <= 3'd0;
                // data holds its previous value
                // valid already cleared
            end else begin
                // Active transfer
                if (sclk_rising) begin
                    if (bit_cnt == 3'd7) begin
                        // Last bit of the byte
                        data  <= {shift_reg[6:0], mosi_syncd};
                        valid <= 1'b1;          // one‑clock‑cycle pulse
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;      // optional clear
                    end else begin
                        // Shift in next bit
                        shift_reg <= {shift_reg[6:0], mosi_syncd};
                        bit_cnt   <= bit_cnt + 3'd1;
                    end
                end
                // else: no sclk edge, keep current state
            end
        end
    end

endmodule
