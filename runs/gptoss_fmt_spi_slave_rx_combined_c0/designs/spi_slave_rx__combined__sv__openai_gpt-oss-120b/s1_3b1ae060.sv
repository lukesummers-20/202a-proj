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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;   // idle high
            cs_n_sync1 <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // Receiver registers
    // ------------------------------------------------------------
    logic [2:0]   bit_cnt;          // counts bits 0‑7
    logic [7:0]   shift_reg;       // shift register for incoming bits
    logic [7:0]   data_reg;        // registered output data
    logic         valid_reg;       // registered valid pulse

    // Output assignments
    assign data  = data_reg;
    assign valid = valid_reg;

    // ------------------------------------------------------------
    // Main reception logic (all in clk domain)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // synchronous view of cs_n
            if (cs_n_sync1) begin                     // idle condition
                bit_cnt   <= 3'd0;
                valid_reg <= 1'b0;
                // shift_reg may retain its value; it will be overwritten on next reception
            end else if (sclk_sync0 && !sclk_sync1) begin // rising edge of sclk (after sync)
                if (bit_cnt < 3'd7) begin
                    shift_reg <= {shift_reg[6:0], mosi_sync1};
                    bit_cnt   <= bit_cnt + 1'b1;
                    valid_reg <= 1'b0;
                end else begin // bit_cnt == 7, last bit of the byte
                    data_reg  <= {shift_reg[6:0], mosi_sync1};
                    valid_reg <= 1'b1;               // one‑cycle pulse
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;               // clear for next byte
                end
            end else begin
                valid_reg <= 1'b0;   // ensure pulse is only one cycle
            end
        end
    end
endmodule
