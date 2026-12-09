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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        sclk_sync <= {sclk_sync[0], sclk};
        mosi_sync <= {mosi_sync[0], mosi};
        cs_n_sync <= {cs_n_sync[0], cs_n};
    end

    // --------------------------------------------------------------------
    // Edge detection for SCLK (rising edge)
    // --------------------------------------------------------------------
    logic sclk_rising;
    always_comb sclk_rising =  sclk_sync[1] && !sclk_sync[0];

    // --------------------------------------------------------------------
    // Internal registers
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_count;   // counts 0‑7

    // --------------------------------------------------------------------
    // Main state machine (purely sequential)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0 – reset
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end
        else begin
            // Default: no pulse unless generated below
            valid <= 1'b0;

            if (cs_n_sync[1]) begin            // E1 – idle (CS high)
                bit_count <= 3'd0;
                // data unchanged, valid already cleared
            end
            else if (sclk_rising) begin        // Activity while CS low
                if (bit_count < 3'd7) begin    // E2 – collecting bits
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_count <= bit_count + 1;
                end
                else begin                     // E3 – last bit, byte complete
                    data      <= {shift_reg[6:0], mosi_sync[1]};
                    valid     <= 1'b1;          // one‑cycle pulse
                    bit_count <= 3'd0;
                    shift_reg <= 8'd0;        // optional clear
                end
            end
            // else E4 – nothing to do, valid already 0
        end
    end

endmodule
