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
    // 2‑stage synchronizers for async inputs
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

    // Synchronized versions
    logic sclk_s, mosi_s, cs_n_s;
    assign sclk_s = sclk_sync[1];
    assign mosi_s = mosi_sync[1];
    assign cs_n_s = cs_n_sync[1];

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge after sync)
    // ------------------------------------------------------------
    logic sclk_prev, sclk_rising;

    always_ff @(posedge clk) begin
        sclk_prev   <= sclk_s;
        sclk_rising <= sclk_s && !sclk_prev;
    end

    // ------------------------------------------------------------
    // Reception logic
    // ------------------------------------------------------------
    logic [6:0] shift_reg;          // holds the first 7 bits
    logic [2:0] bit_count;          // 0‑7

    // default assignments for combinational part
    logic       valid_next;
    logic [7:0] data_next;
    logic [6:0] shift_next;
    logic [2:0] count_next;

    always_comb begin
        // keep previous values by default
        valid_next = 1'b0;
        data_next  = data;
        shift_next = shift_reg;
        count_next = bit_count;

        if (!rst_n) begin
            // asynchronous reset handled in sequential block
        end
        else if (cs_n_s) begin               // chip not selected
            count_next = 3'd0;
            valid_next = 1'b0;
            // data unchanged, shift_reg unchanged
        end
        else if (sclk_rising) begin          // receive a bit
            if (bit_count < 3'd7) begin
                shift_next = {shift_reg[5:0], mosi_s};
                count_next = bit_count + 3'd1;
                valid_next = 1'b0;
            end
            else begin // bit_count == 7 → last bit of the byte
                data_next  = {shift_reg, mosi_s};
                valid_next = 1'b1;
                count_next = 3'd0;
                shift_next = 7'd0; // optional clear
            end
        end
        else begin
            valid_next = 1'b0; // ensure pulse is single‑cycle
        end
    end

    // ------------------------------------------------------------
    // Sequential registers
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 7'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            bit_count <= count_next;
            shift_reg <= shift_next;
            data      <= data_next;
            valid     <= valid_next;
        end
    end

endmodule
