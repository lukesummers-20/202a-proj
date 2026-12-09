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
    // Two‑stage synchronizer for each asynchronous signal
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_sync0,   cs_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_sync0   <= 1'b1;   // cs idle high
            cs_sync1   <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
        end
    end

    // ---------- Edge detection ----------
    // Detect rising edge of the synchronized sclk
    logic sclk_sync1_prev;
    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_sync1_prev <= 1'b0;
        else
            sclk_sync1_prev <= sclk_sync1;
    end

    logic sclk_rising;
    assign sclk_rising =  sclk_sync1 && !sclk_sync1_prev;

    // ---------- Main receiver ----------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // Default assignments for sequential block
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // idle condition: chip select inactive
            if (cs_sync1) begin
                bit_count <= 3'd0;
                valid     <= 1'b0;
                // shift_reg and data retain their values
            end
            // active transfer
            else if (sclk_rising) begin
                if (bit_count < 3'd7) begin
                    // Shift in next bit
                    shift_reg <= {shift_reg[6:0], mosi_sync1};
                    bit_count <= bit_count + 1'b1;
                    valid     <= 1'b0;
                end else begin // bit_count == 7, last bit of a byte
                    data      <= {shift_reg[6:0], mosi_sync1};
                    valid     <= 1'b1;          // one‑cycle pulse
                    bit_count <= 3'd0;
                    shift_reg <= 8'd0;          // optional clear
                end
            end
            else begin
                // No sclk edge, keep state, deassert valid
                valid <= 1'b0;
            end
        end
    end

endmodule
