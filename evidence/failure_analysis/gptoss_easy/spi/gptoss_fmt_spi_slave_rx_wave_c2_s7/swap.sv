module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active‑low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master‑out slave‑in data
    input  logic       cs_n,   // active‑low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one‑clk‑cycle pulse when data is updated
);

    // ------------------------------------------------------------
    // 1. Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;
    logic mosi_sync_0, mosi_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1;   // cs_n idle (high)
            cs_n_sync_1 <= 1'b1;
            mosi_sync_0  <= 1'b0;
            mosi_sync_1  <= 1'b0;
        end else begin
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;

            mosi_sync_0  <= mosi;
            mosi_sync_1  <= mosi_sync_0;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection and active‑low CS decode
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_active; // 1 when CS is asserted (low)

    always_comb begin
        sclk_rising =  !sclk_sync_1 && sclk_sync_0;   // rising edge after sync
        cs_active   = !cs_n_sync_1;                  // active‑low chip‑select
    end

    // ------------------------------------------------------------
    // 3. Simple FSM: IDLE ↔ RX (helps readability)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_RX} state_t;
    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= ST_IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        next_state = state;
        case (state)
            ST_IDLE: if (cs_active)               next_state = ST_RX;
            ST_RX:   if (!cs_active)              next_state = ST_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 4. Bit counter, shift register and output logic
    // ------------------------------------------------------------
    logic [2:0]   bit_cnt;      // counts 0‑7
    logic [7:0]   shift_reg;
    logic        valid_d;

    // Default assignments (prevent latches)
    always_comb begin
        valid_d = 1'b0;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: clear pulse each cycle
            valid <= 1'b0;

            // Either CS de‑asserted or we are in IDLE – reset counters
            if (state == ST_IDLE) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
            else begin // ST_RX  – CS active
                if (sclk_rising) begin
                    // Shift in MSB‑first (mosi sampled on rising edge)
                    shift_reg <= {shift_reg[6:0], mosi_sync_1};

                    if (bit_cnt == 3'd7) begin
                        // Whole byte received
                        data      <= {shift_reg[6:0], mosi_sync_1};
                        valid     <= 1'b1;          // one‑cycle pulse
                        bit_cnt   <= 3'd0;          // start next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end

endmodule
