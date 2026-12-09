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
    // Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1, sclk_sync_d;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        // sclk
        sclk_sync0 <= sclk;
        sclk_sync1 <= sclk_sync0;
        sclk_sync_d <= sclk_sync1;

        // mosi
        mosi_sync0 <= mosi;
        mosi_sync1 <= mosi_sync0;

        // cs_n
        cs_n_sync0 <= cs_n;
        cs_n_sync1 <= cs_n_sync0;
    end

    // Detect rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 && !sclk_sync_d;

    // Active‑low chip‑select after synchronization
    logic cs_n_active;
    assign cs_n_active = ~cs_n_sync1;

    // ------------------------------------------------------------
    // State machine (idle / receiving)
    // ------------------------------------------------------------
    typedef enum logic [0:0] {ST_IDLE, ST_ACTIVE} state_t;
    state_t state, next_state;

    always_comb begin
        next_state = (cs_n_active) ? ST_ACTIVE : ST_IDLE;
    end

    // ------------------------------------------------------------
    // Receive logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;
    logic       valid_reg;

    // Registers (synchronous reset)
    always_ff @(posedge clk) begin
        // synchronous reset
        if (!rst_n) begin
            state      <= ST_IDLE;
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            data       <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            state <= next_state;

            // Default: no valid pulse
            valid_reg <= 1'b0;

            if (state == ST_ACTIVE) begin
                if (sclk_rising) begin
                    // Shift in the new bit (LSB insertion, MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync1};

                    if (bit_cnt == 3'd7) begin
                        // Byte complete
                        data      <= {shift_reg[6:0], mosi_sync1}; // new shifted value
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0; // start next byte immediately
                    end else begin
                        bit_cnt <= bit_cnt + 1;
                    end
                end
            end else begin // ST_IDLE
                // Discard any partial byte when CS is high
                shift_reg <= 8'd0;
                bit_cnt   <= 3'd0;
            end
        end
    end

    assign valid = valid_reg;

endmodule
