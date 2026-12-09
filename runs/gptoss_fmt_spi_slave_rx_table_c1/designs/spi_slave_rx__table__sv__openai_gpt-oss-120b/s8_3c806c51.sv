module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // ---------- Synchronizers ----------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b11;   // default inactive (cs_n high)
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // Synced versions
    logic sclk_rising;
    logic cs_n_syncd;
    logic mosi_syncd;

    assign sclk_rising =  sclk_sync[1] && !sclk_sync[0];
    assign cs_n_syncd  = cs_n_sync[1];
    assign mosi_syncd  = mosi_sync[1];

    // ---------- Receive logic ----------
    logic [2:0] bit_cnt;          // 0..7
    logic [7:0] shift_reg;        // shift register for incoming bits

    always_ff @(posedge clk) begin
        if (!rst_n) begin               // E0
            bit_cnt <= 3'd0;
            shift_reg <= 8'd0;
            data <= 8'd0;
            valid <= 1'b0;
        end else if (cs_n_syncd) begin  // E1 : cs_n high (idle)
            bit_cnt <= 3'd0;
            valid <= 1'b0;
            // data and shift_reg retain their values
        end else if (sclk_rising) begin // SPI clock edge while cs_n low
            if (bit_cnt < 3'd7) begin    // E2
                shift_reg <= {shift_reg[6:0], mosi_syncd};
                bit_cnt   <= bit_cnt + 1'b1;
                valid     <= 1'b0;
            end else begin               // bit_cnt == 7  → E3
                data  <= {shift_reg[6:0], mosi_syncd};
                valid <= 1'b1;            // pulse for one cycle
                bit_cnt <= 3'd0;
                shift_reg <= 8'd0;        // optional clear
            end
        end else begin                  // E4 : no relevant event
            valid <= 1'b0;
            // other registers unchanged
        end
    end

endmodule
