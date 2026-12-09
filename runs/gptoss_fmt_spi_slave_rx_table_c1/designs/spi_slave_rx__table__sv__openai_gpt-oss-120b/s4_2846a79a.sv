module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // ---------- 2‑stage synchronizers for async signals ----------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        // sclk synchronizer
        sclk_sync[0] <= sclk;
        sclk_sync[1] <= sclk_sync[0];

        // mosi synchronizer
        mosi_sync[0] <= mosi;
        mosi_sync[1] <= mosi_sync[0];

        // cs_n synchronizer
        cs_n_sync[0] <= cs_n;
        cs_n_sync[1] <= cs_n_sync[0];
    end

    // ---------- Edge detection ----------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[1] & ~sclk_sync[0]; // 1‑cycle rising edge

    // ---------- Reception registers ----------
    logic [2:0] bit_count;          // counts 0 … 7
    logic [6:0] shift_reg;          // holds previously received bits

    // ---------- Main state machine ----------
    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0 : reset
            bit_count <= 3'd0;
            shift_reg <= 7'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end
        else if (cs_n_sync[1]) begin          // E1 : chip not selected
            bit_count <= 3'd0;
            valid     <= 1'b0;
            // data retained, shift_reg unchanged
        end
        else if (sclk_rising) begin           // sclk edge while cs_n active
            if (bit_count < 3'd7) begin        // E2 : receiving bits 0‑6
                shift_reg <= {shift_reg[5:0], mosi_sync[1]};
                bit_count <= bit_count + 3'd1;
                valid     <= 1'b0;
            end
            else begin                        // E3 : 8th bit received
                data      <= {shift_reg, mosi_sync[1]};
                valid     <= 1'b1;            // one‑cycle pulse
                bit_count <= 3'd0;
                shift_reg <= 7'd0;            // optional clear
            end
        end
        else begin                            // E4 : no relevant event
            valid <= 1'b0;
            // all other registers hold their value
        end
    end

endmodule
