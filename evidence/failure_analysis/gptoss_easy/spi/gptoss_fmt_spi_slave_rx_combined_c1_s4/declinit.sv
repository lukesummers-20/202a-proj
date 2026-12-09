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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // Synchronized stable values
    logic sclk_syncd; assign sclk_syncd = sclk_sync[1];
    logic mosi_syncd; assign mosi_syncd = mosi_sync[1];
    logic cs_n_syncd; assign cs_n_syncd = cs_n_sync[1];

    // Detect a rising edge of the synchronized SPI clock
    logic sclk_rising;
    assign sclk_rising = sclk_syncd & ~sclk_sync[0];

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0‑7
    logic [7:0] shift_reg;    // shift register for incoming bits

    // Default outputs
    assign data  = data_reg;
    assign valid = valid_reg;

    // Registers for outputs (to satisfy always_ff assignment)
    logic [7:0] data_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // E0: reset
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else if (cs_n_syncd) begin
            // E1: idle when cs_n high
            bit_cnt   <= 3'd0;
            valid_reg <= 1'b0;
            // data_reg holds its value
        end else begin
            // cs_n low – active transaction
            if (sclk_rising) begin
                if (bit_cnt < 3'd7) begin
                    // E2: shift in bit, count 0‑6
                    shift_reg <= {shift_reg[6:0], mosi_syncd};
                    bit_cnt   <= bit_cnt + 1'b1;
                    valid_reg <= 1'b0;
                end else begin
                    // E3: last bit received, form byte, pulse valid
                    data_reg  <= {shift_reg[6:0], mosi_syncd};
                    valid_reg <= 1'b1;
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0; // optional clear
                end
            end else begin
                // No clock edge – hold state, ensure valid is low
                valid_reg <= 1'b0;
            end
        end
    end
endmodule
