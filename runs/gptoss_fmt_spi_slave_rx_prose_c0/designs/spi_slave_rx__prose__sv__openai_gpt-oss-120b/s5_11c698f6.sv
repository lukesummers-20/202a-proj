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
    // 1. Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    // sclk synchronizer (2‑stage) + one‑cycle delayed version for edge detect
    logic sclk_meta, sclk_sync, sclk_sync_d;
    // mosi synchronizer (2‑stage)
    logic mosi_meta, mosi_sync;
    // cs_n synchronizer (2‑stage)
    logic cs_n_meta, cs_n_sync;

    // Synchronizer registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // sclk
            sclk_meta      <= 1'b0;
            sclk_sync      <= 1'b0;
            sclk_sync_d    <= 1'b0;
            // mosi
            mosi_meta      <= 1'b0;
            mosi_sync      <= 1'b0;
            // cs_n (idle high)
            cs_n_meta      <= 1'b1;
            cs_n_sync      <= 1'b1;
        end else begin
            // sclk
            sclk_meta      <= sclk;
            sclk_sync      <= sclk_meta;
            sclk_sync_d    <= sclk_sync;
            // mosi
            mosi_meta      <= mosi;
            mosi_sync      <= mosi_meta;
            // cs_n
            cs_n_meta      <= cs_n;
            cs_n_sync      <= cs_n_meta;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection (rising edge of sclk in the clk domain)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync && !sclk_sync_d;

    // ------------------------------------------------------------
    // 3. Simple state machine (IDLE / RECEIVE)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE  = 2'b00,
        S_RX    = 2'b01
    } state_t;

    state_t state, next_state;

    // Next‑state logic
    always_comb begin
        case (state)
            S_IDLE:  next_state = cs_n_sync ? S_IDLE : S_RX;
            S_RX:    next_state = cs_n_sync ? S_IDLE : S_RX;
            default: next_state = S_IDLE;
        endcase
    end

    // State register
    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // ------------------------------------------------------------
    // 4. Receiver core: shift register, bit counter, data & valid
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default pulse de‑assertion
            valid_reg <= 1'b0;

            if (state == S_IDLE) begin
                // Idle: clear counter, hold last data
                bit_cnt <= 3'd0;
            end else begin // S_RX
                if (sclk_rising) begin
                    // Shift in new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync};

                    if (bit_cnt == 3'd7) begin
                        // Byte complete
                        data      <= {shift_reg[6:0], mosi_sync};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0; // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
        end
    end

    assign valid = valid_reg;

endmodule
