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
    // 1. Synchronizers for asynchronous inputs (2‑stage)
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b1; // cs_n idle high (inactive)
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_sync   <= {cs_sync[0], cs_n};
        end
    end

    // --------------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge after synchronization)
    // --------------------------------------------------------------------
    logic sclk_rise;
    assign sclk_rise = (!sclk_sync[1] && sclk_sync[0]);

    // --------------------------------------------------------------------
    // 3. Receiver registers
    // --------------------------------------------------------------------
    logic [6:0] shift_reg;            // holds bits 7..1
    logic [2:0] bit_cnt;             // counts 0..7

    // --------------------------------------------------------------------
    // 4. Main state machine (simple conditional logic)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt <= 3'd0;
            shift_reg <= 7'd0;
            data   <= 8'd0;
            valid  <= 1'b0;
        end else begin
            // default: no valid pulse unless generated below
            valid <= 1'b0;

            // Idle condition – chip select not active
            if (cs_sync[1]) begin
                bit_cnt <= 3'd0;
                // data and shift_reg stay unchanged (spec: data unchanged)
            end
            // Active condition – capture bits on sclk rising edge
            else if (sclk_rise) begin
                if (bit_cnt < 3'd7) begin
                    // Shift in next bit, increment counter
                    shift_reg <= {shift_reg[5:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 1'b1;
                end else begin // bit_cnt == 7, last bit arriving
                    data  <= {shift_reg, mosi_sync[1]};
                    valid <= 1'b1;          // one‑cycle pulse
                    bit_cnt <= 3'd0;
                    shift_reg <= 7'd0;      // optional clear
                end
            end
            // otherwise: retain current state (valid already forced low)
        end
    end

endmodule
