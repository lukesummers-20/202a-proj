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
    // 1. 2‑stage synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b11;          // cs_n default inactive (high)
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // --------------------------------------------------------------------
    // 2. Edge detector for sclk (rising edge after synchronization)
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0];

    // --------------------------------------------------------------------
    // 3. Simple state machine: IDLE when cs_n is high, RX when low
    // --------------------------------------------------------------------
    typedef enum logic {S_IDLE, S_RX} state_t;
    state_t   state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE : if (!cs_n_sync[1])  next_state = S_RX;
            S_RX   : if ( cs_n_sync[1])  next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // 4. Bit counter, shift register, output logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default assignments
            state <= next_state;
            valid <= 1'b0;

            if (state == S_RX) begin
                if (sclk_rising) begin
                    // shift in the sampled MOSI bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                    if (bit_cnt == 3'd7) begin
                        // last bit received: output the byte and pulse valid
                        data  <= {shift_reg[6:0], mosi_sync[1]};
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;               // prepare for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // IDLE state (cs_n high): clear bit counter
                bit_cnt <= 3'd0;
            end
        end
    end

endmodule
