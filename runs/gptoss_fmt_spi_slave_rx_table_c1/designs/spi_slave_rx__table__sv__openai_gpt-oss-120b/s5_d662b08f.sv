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
    // 2‑stage synchronizers for async inputs
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1, sclk_sync_d;
    logic mosi_sync0,  mosi_sync1;
    logic cs_n_sync0,  cs_n_sync1;

    always_ff @(posedge clk) begin
        // sclk synchronizer
        sclk_sync0 <= sclk;
        sclk_sync1 <= sclk_sync0;
        sclk_sync_d <= sclk_sync1;

        // mosi synchronizer
        mosi_sync0 <= mosi;
        mosi_sync1 <= mosi_sync0;

        // cs_n synchronizer
        cs_n_sync0 <= cs_n;
        cs_n_sync1 <= cs_n_sync0;
    end

    // Detect rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising =  sclk_sync1 & ~sclk_sync_d;

    // --------------------------------------------------------------------
    // Receiver registers
    // --------------------------------------------------------------------
    logic [2:0] bit_count;          // counts 0‑7
    logic [6:0] shift_reg;          // holds bits 7…1 while receiving
    logic       valid_reg;

    // Output registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // E0: synchronous reset
            bit_count <= 3'd0;
            shift_reg <= 7'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end
        else if (cs_n_sync1) begin
            // E1: chip not selected – idle
            bit_count <= 3'd0;
            valid_reg <= 1'b0;
            // data holds previous byte; shift_reg unchanged
        end
        else if (sclk_rising) begin
            // E2 / E3: shift in a bit on each rising edge of sclk
            if (bit_count < 3'd7) begin
                // Not yet a full byte
                shift_reg <= {shift_reg[5:0], mosi_sync1};
                bit_count <= bit_count + 1'b1;
                valid_reg <= 1'b0;
            end
            else begin
                // Received the 8th bit – produce a byte
                data      <= {shift_reg, mosi_sync1};
                valid_reg <= 1'b1;    // one‑cycle pulse
                bit_count <= 3'd0;
                shift_reg <= 7'd0;    // optional clear
            end
        end
        else begin
            // E4: default – no valid pulse
            valid_reg <= 1'b0;
            // other registers hold their values
        end
    end

    // --------------------------------------------------------------------
    // Assign output
    // --------------------------------------------------------------------
    assign valid = valid_reg;

endmodule
