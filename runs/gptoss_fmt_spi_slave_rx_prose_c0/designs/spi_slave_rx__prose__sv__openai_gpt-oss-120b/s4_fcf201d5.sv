module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // -----------------------------
    // Synchronizers for async inputs
    // -----------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_sync[0]   <= cs_n;
            cs_sync[1]   <= cs_sync[0];
        end
    end

    // -----------------------------
    // Edge detection and CS status
    // -----------------------------
    logic sclk_rising;
    logic cs_active;

    assign sclk_rising =  sclk_sync[1] & ~sclk_sync[0];   // rising edge in clk domain
    assign cs_active   = ~cs_sync[1];                    // 1 = chip selected

    // -----------------------------
    // Simple state machine
    // -----------------------------
    typedef enum logic {IDLE, ACTIVE} state_t;
    state_t state, next_state;

    always_comb begin
        if (cs_active)
            next_state = ACTIVE;
        else
            next_state = IDLE;
    end

    // -----------------------------
    // Reception logic
    // -----------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;        // shift register for incoming bits

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // state update
            state <= next_state;

            // IDLE: clear counters and shift register
            if (state == IDLE) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
                valid     <= 1'b0;
            end
            // ACTIVE: receive bits on sclk rising edges
            else begin // ACTIVE
                if (sclk_rising) begin
                    // shift in new bit
                    logic [7:0] new_shift;
                    new_shift = {shift_reg[6:0], mosi_sync[1]};

                    if (bit_cnt == 3'd7) begin
                        data      <= new_shift; // final byte
                        valid     <= 1'b1;      // one‑cycle pulse
                        shift_reg <= 8'd0;      // ready for next byte
                        bit_cnt   <= 3'd0;
                    end else begin
                        shift_reg <= new_shift;
                        bit_cnt   <= bit_cnt + 1'b1;
                        valid     <= 1'b0;
                    end
                end else begin
                    // no sclk edge – keep valid low
                    valid <= 1'b0;
                end
            end
        end
    end

endmodule
