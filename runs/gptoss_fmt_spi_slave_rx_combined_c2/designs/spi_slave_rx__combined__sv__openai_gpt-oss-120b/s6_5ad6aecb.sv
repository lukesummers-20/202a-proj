module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // --------- Synchronizers for async inputs ----------
    logic sclk_sync0, sclk_sync1, sclk_sync1_d;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        // sclk synchronizer
        sclk_sync0      <= sclk;
        sclk_sync1      <= sclk_sync0;
        sclk_sync1_d    <= sclk_sync1;

        // mosi synchronizer
        mosi_sync0      <= mosi;
        mosi_sync1      <= mosi_sync0;

        // cs_n synchronizer
        cs_n_sync0      <= cs_n;
        cs_n_sync1      <= cs_n_sync0;
    end

    // --------- Edge detection ----------
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 && !sclk_sync1_d;

    // --------- Reception logic ----------
    logic [2:0] bit_count;      // counts 0..7
    logic [7:0] shift_reg;     // shift register for incoming bits
    logic       valid_reg;     // internal valid pulse

    always_ff @(posedge clk) begin
        if (!rst_n) begin                     // E0: reset
            bit_count <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end
        else if (cs_n_sync1) begin            // E1: idle when CS high
            bit_count <= 3'd0;
            valid_reg <= 1'b0;                // valid de‑asserted
            // data retains previous value
        end
        else if (sclk_rising) begin           // Process on each SCLK rising edge
            if (bit_count < 3'd7) begin        // E2: shift bits 0..6
                shift_reg <= {shift_reg[6:0], mosi_sync1};
                bit_count <= bit_count + 1'b1;
                valid_reg <= 1'b0;
            end
            else begin                         // E3: last bit received
                data      <= {shift_reg[6:0], mosi_sync1};
                valid_reg <= 1'b1;              // one‑cycle pulse
                bit_count <= 3'd0;
                shift_reg <= 8'd0;              // optional clear
            end
        end
        else begin                             // E4: default – de‑assert valid
            valid_reg <= 1'b0;
        end
    end

    assign valid = valid_reg;

endmodule
