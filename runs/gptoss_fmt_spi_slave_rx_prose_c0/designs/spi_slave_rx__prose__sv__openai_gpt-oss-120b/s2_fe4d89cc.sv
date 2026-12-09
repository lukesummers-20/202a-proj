module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // -----------------------------------------------------------------
    // 1. Synchronizers for asynchronous SPI signals
    // -----------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0,  mosi_sync_1;
    logic cs_n_sync_0,  cs_n_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1; // cs_n idle high
            cs_n_sync_1 <= 1'b1;
        end else begin
            // two‑stage synchronizer
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;
        end
    end

    // -----------------------------------------------------------------
    // 2. Edge detection and decoded control signals
    // -----------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_0 && !sclk_sync_1;   // 0 → 1 transition

    logic cs_n_active;
    assign cs_n_active = !cs_n_sync_0;                 // low = active

    // -----------------------------------------------------------------
    // 3. Simple FSM (Idle / Receiving)
    // -----------------------------------------------------------------
    typedef enum logic [0:0] {
        ST_IDLE,
        ST_RX
    } state_t;

    state_t state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            ST_IDLE: if (cs_n_active)           next_state = ST_RX;
            ST_RX:   if (!cs_n_active)           next_state = ST_IDLE;
            default:                              next_state = ST_IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= ST_IDLE;
        else
            state <= next_state;
    end

    // -----------------------------------------------------------------
    // 4. Reception logic (bit counter, shift register, valid pulse)
    // -----------------------------------------------------------------
    logic [2:0] bit_cnt;               // counts 0‑7
    logic [7:0] shift_reg;
    logic [7:0] shifted;

    assign shifted = {shift_reg[6:0], mosi_sync_0};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: no pulse
            valid <= 1'b0;

            if (state == ST_IDLE) begin
                // idle – clear counters
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else begin // ST_RX
                if (sclk_rising) begin
                    // shift in new bit
                    shift_reg <= shifted;

                    if (bit_cnt == 3'd7) begin
                        // complete byte received
                        data  <= shifted;
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;   // start next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end
endmodule
