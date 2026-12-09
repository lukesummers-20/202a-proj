module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // ------------------------------------------------------------------------
    // 2‑stage synchronizer for all asynchronous inputs
    // ------------------------------------------------------------------------
    typedef struct packed {
        logic sclk;
        logic mosi;
        logic cs_n;
    } async_sync_t;

    async_sync_t sync0, sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sync0 <= '{sclk:1'b0, mosi:1'b0, cs_n:1'b1};
            sync1 <= '{sclk:1'b0, mosi:1'b0, cs_n:1'b1};
        end else begin
            sync0.sclk <= sclk;
            sync0.mosi <= mosi;
            sync0.cs_n <= cs_n;
            sync1      <= sync0;
        end
    end

    // detect a rising edge on the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = sync0.sclk & ~sync1.sclk;

    // ------------------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------------------
    logic [2:0]   bit_count;   // counts bits 0‑7
    logic [7:0]   shift_reg;   // shift register for incoming bits

    // ------------------------------------------------------------------------
    // Main sequential logic (evaluated in clk domain)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else if (sync1.cs_n) begin       // E1 – idle (cs_n high)
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data and shift_reg are left unchanged
        end else if (sclk_rising) begin       // E2 / E3 – rising edge on sclk
            if (bit_count < 3'd7) begin       // E2
                shift_reg <= {shift_reg[6:0], sync0.mosi};
                bit_count <= bit_count + 1'b1;
                valid     <= 1'b0;
            end else begin                     // E3 – last bit of the byte
                data      <= {shift_reg[6:0], sync0.mosi};
                valid     <= 1'b1;             // one‑cycle pulse
                bit_count <= 3'd0;
                shift_reg <= 8'd0;            // optional clear
            end
        end else begin                         // E4 – no relevant event
            valid <= 1'b0;
            // all other registers retain their values
        end
    end

endmodule
