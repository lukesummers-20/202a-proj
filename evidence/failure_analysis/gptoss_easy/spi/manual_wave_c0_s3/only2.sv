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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // ------------------------------------------------------------
    // Edge detectors (derived from synchronized signals)
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_n_falling;
    logic cs_n_rising;

    // ------------------------------------------------------------
    // Receiver state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        RECEIVE = 2'd1
    } state_t;

    state_t   cur_state, nxt_state;

    // ------------------------------------------------------------
    // Bit counter and shift register
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0..7
    logic [7:0] shift_reg;

    // ------------------------------------------------------------
    // Combinational logic for edge detection and next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // Default assignments
        sclk_rising   = 1'b0;
        cs_n_falling  = 1'b0;
        cs_n_rising   = 1'b0;
        nxt_state     = cur_state;

        // Detect edges using the two‑stage synchronizers
        sclk_rising  =  sclk_sync[1] && !sclk_sync[0];
        cs_n_falling = !cs_n_sync[1] &&  cs_n_sync[0];
        cs_n_rising  =  cs_n_sync[0] && !cs_n_sync[1];

        // State transitions
        case (cur_state)
            IDLE: begin
                if (cs_n_falling)
                    nxt_state = RECEIVE;
            end
            RECEIVE: begin
                if (cs_n_rising)
                    nxt_state = IDLE;
            end
            default: nxt_state = IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic: synchronizers, receiver, registers
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin : sync_and_receive
        // synchronous reset (sampled on clk)
        if (!rst_n) begin
            // synchronizer registers
            sclk_sync   <= 2'b00;
            mosi_sync   <= 2'b00;
            cs_n_sync   <= 2'b11;   // cs_n idle high

            // receiver state
            cur_state   <= IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;
            data        <= 8'd0;
            valid       <= 1'b0;
        end else begin
            // ----- 1. shift in the synchronizers -----
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};

            // ----- 2. state register -----
            cur_state <= nxt_state;

            // ----- 3. default pulse -----
            valid <= 1'b0;   // have a one‑cycle pulse only when asserted below

            // ----- 4. receiver operation -----
            if (cur_state == RECEIVE) begin
                // sample MOSI on every rising edge of SCLK while CS_N is active (low)
                if (sclk_rising) begin
                    // shift in MSB first
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    bit_cnt   <= bit_cnt + 3'd1;

                    // when the 8th bit (bit_cnt == 7 before increment) has been sampled:
                    if (bit_cnt == 3'd7) begin
                        data  <= {shift_reg[6:0], mosi_sync[1]}; // complete byte
                        valid <= 1'b1;                         // one‑cycle pulse
                        bit_cnt <= 3'd0;                       // ready for next byte
                    end
                end
            end

            // ----- 5. CS_N edge handling -----
            // Any transition of CS_N aborts a partial byte
            if (cs_n_falling) begin
                // start of a new transaction: clear shift register and counter
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
            if (cs_n_rising) begin
                // transaction ended: discard any partial data
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end

endmodule
