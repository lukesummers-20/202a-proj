module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // ---------------------------------------------------------------------
    // 1. Synchronise asynchronous inputs into clk domain
    // ---------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b11; // cs_n idle high after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ---------------------------------------------------------------------
    // 2. Detect a rising edge of SCLK (after synchronisation)
    // ---------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[1] & ~sclk_sync[0];

    // ---------------------------------------------------------------------
    // 3. Simple state machine: IDLE ↔ RECEIVE
    // ---------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_RX   = 2'b01
    } state_t;

    state_t  cur_state, nxt_state;

    // State register
    always_ff @(posedge clk) begin
        if (!rst_n)
            cur_state <= S_IDLE;
        else
            cur_state <= nxt_state;
    end

    // Next‑state logic
    always_comb begin
        nxt_state = cur_state;
        case (cur_state)
            S_IDLE: if (!cs_n_sync[1])           // cs_n fell -> start transfer
                        nxt_state = S_RX;
            S_RX:   if (cs_n_sync[1])            // cs_n returned high -> stop
                        nxt_state = S_IDLE;
        endcase
    end

    // ---------------------------------------------------------------------
    // 4. Bit counter, shift register and output generation
    // ---------------------------------------------------------------------
    logic [2:0] bit_cnt;          // 0‑7
    logic [7:0] shift_reg;

    // Default assignments
    always_ff @(posedge clk) valid <= rst_n && (cur_state == S_RX) && sclk_rising && (bit_cnt == 3'd7);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
        end else begin
            // Default: keep previous values
            // (synthesizable because they are not assigned in this clock)
            if (cur_state == S_IDLE) begin
                // When idle we clear the counter; shift_reg retained
                bit_cnt <= 3'd0;
            end else if (cur_state == S_RX) begin
                if (sclk_rising) begin
                    if (bit_cnt == 3'd7) begin
                        // Last bit captured – compose the byte
                        data      <= {shift_reg[6:0], mosi_sync[1]};
                        // Reset for next byte
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end else begin
                        // Shift in the received bit
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                        bit_cnt   <= bit_cnt + 1'b1;
                    end
                end
            end
        end
    end
endmodule
