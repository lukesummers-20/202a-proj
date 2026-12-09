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
    // Synchronizers for asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    // --------------------------------------------------------------------
    // Edge detection for SPI clock (rising edge in clk domain)
    // --------------------------------------------------------------------
    logic sclk_rising;
    always_comb sclk_rising = (sclk_sync[1] && !sclk_sync[0]);

    // --------------------------------------------------------------------
    // State machine to track idle / active transfer
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE   = 2'b00,
        ST_ACTIVE = 2'b01
    } spi_state_t;

    spi_state_t state, next_state;

    always_comb begin
        case (state)
            ST_IDLE:   next_state = (cs_sync[1] == 1'b0) ? ST_ACTIVE : ST_IDLE;
            ST_ACTIVE: next_state = (cs_sync[1] == 1'b1) ? ST_IDLE   : ST_ACTIVE;
            default:   next_state = ST_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Counters and shift register for received byte
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;               // counts 0..7
    logic [7:0] shift_reg;
    logic [7:0] shift_next;

    assign shift_next = {shift_reg[6:0], mosi_sync[1]};

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset synchronizers
            sclk_sync <= 2'b00;
            cs_sync   <= 2'b11;
            mosi_sync <= 2'b00;

            // reset state machine and data path
            state     <= ST_IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // ------------------------------------------------------------
            // 1. Synchronize asynchronous inputs
            // ------------------------------------------------------------
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0],   cs_n};
            mosi_sync <= {mosi_sync[0], mosi};

            // ------------------------------------------------------------
            // 2. State register update
            // ------------------------------------------------------------
            state <= next_state;

            // ------------------------------------------------------------
            // 3. Default valid pulse de‑assertion
            // ------------------------------------------------------------
            valid <= 1'b0;

            // ------------------------------------------------------------
            // 4. Data acquisition when in active state
            // ------------------------------------------------------------
            if (state == ST_ACTIVE) begin
                if (sclk_rising) begin
                    // shift incoming bit
                    shift_reg <= shift_next;

                    if (bit_cnt == 3'd7) begin
                        // last bit of the byte received
                        data  <= shift_next;   // captured complete byte
                        valid <= 1'b1;        // one‑cycle pulse
                        bit_cnt <= 3'd0;      // start next byte immediately
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end else begin
                // In idle state, clear bit counter (shift register can retain value)
                bit_cnt <= 3'd0;
            end
        end
    end

endmodule
