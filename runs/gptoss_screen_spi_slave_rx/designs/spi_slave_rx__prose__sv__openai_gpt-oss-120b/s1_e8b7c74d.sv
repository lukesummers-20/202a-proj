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
    // Synchronizers for asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_sync   <= 2'b11;   // cs_n idle high
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_sync   <= {cs_sync[0],   cs_n};
        end
    end

    // ------------------------------------------------------------
    // Edge detection (rising edge of synchronized sclk)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[1] & ~sclk_sync[0];

    // ------------------------------------------------------------
    // Chip‑select state (active low)
    // ------------------------------------------------------------
    logic cs_active;
    assign cs_active = ~cs_sync[1];   // low = active

    // ------------------------------------------------------------
    // Simple FSM to track CS activity (optional but meets spec)
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE  = 2'b00,
        S_ACTIVE = 2'b01
    } state_t;

    state_t state, state_next;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= state_next;
    end

    always_comb begin
        state_next = state;
        case (state)
            S_IDLE:  if (cs_active) state_next = S_ACTIVE;
            S_ACTIVE: if (!cs_active) state_next = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Reception logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;        // counts 0‑7
    logic [7:0] shift_reg;     // shifting in received bits

    // Default output values
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data      <= 8'd0;
            valid     <= 1'b0;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
        end else begin
            // De‑assert valid each cycle unless set below
            valid <= 1'b0;

            // Reset counter when CS is inactive (idle state)
            if (state == S_IDLE) begin
                bit_cnt   <= 3'd0;
                // shift_reg retained (holds last complete byte)
            end else begin   // S_ACTIVE
                if (sclk_rising) begin
                    // Capture next bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    if (bit_cnt == 3'd7) begin
                        // Completed a full byte
                        data  <= {shift_reg[6:0], mosi_sync[1]}; // byte just received
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;    // prepare for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
        end
    end

endmodule
