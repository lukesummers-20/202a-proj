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
    // Synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_sync   <= 2'b11;   // cs_n idle high
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0],   cs_n };
        end
    end

    // --------------------------------------------------------------------
    // Edge detection (after synchronization)
    // --------------------------------------------------------------------
    logic sclk_rising;
    logic cs_falling;
    logic cs_rising;
    logic cs_n_low;

    always_comb begin
        // sclk: rising edge when current sample is 1 and previous is 0
        sclk_rising = (sclk_sync[0] && !sclk_sync[1]);

        // cs_n: active low, so low = 0
        cs_n_low   = (cs_sync[0] == 1'b0);

        // Detect transitions of cs_n
        cs_falling = (cs_sync[0] == 1'b0) && (cs_sync[1] == 1'b1); // high → low
        cs_rising  = (cs_sync[0] == 1'b1) && (cs_sync[1] == 1'b0); // low  → high
    end

    // --------------------------------------------------------------------
    // State machine
    // --------------------------------------------------------------------
    typedef enum logic {S_IDLE, S_ACTIVE} state_t;
    state_t            state;
    logic [2:0]        bit_cnt;        // counts 0‑7
    logic [7:0]        shift_reg;      // shift register
    logic [7:0]        data_reg;       // registered output data
    logic              valid_reg;      // registered valid pulse

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // Default: no valid pulse unless generated later
            valid_reg <= 1'b0;

            // ----------------------------------------------------------------
            // Chip‑select handling (re‑align byte boundaries)
            // ----------------------------------------------------------------
            if (cs_falling) begin
                state     <= S_ACTIVE;
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else if (cs_rising) begin
                state     <= S_IDLE;
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end

            // ----------------------------------------------------------------
            // Reception while CS is asserted
            // ----------------------------------------------------------------
            if (state == S_ACTIVE) begin
                if (sclk_rising) begin
                    // Shift in the new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi};

                    if (bit_cnt == 3'd7) begin
                        // Byte complete: capture and generate a one‑cycle pulse
                        data_reg  <= {shift_reg[6:0], mosi};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;   // ready for next byte (if CS stays low)
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
