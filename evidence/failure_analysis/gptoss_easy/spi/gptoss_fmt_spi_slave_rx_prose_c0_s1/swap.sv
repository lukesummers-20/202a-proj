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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;   // chip deselected after reset
            cs_n_sync1 <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
        end
    end

    // --------------------------------------------------------------------
    // Edge detection (rising edge of sclk) – valid only when CS is low
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = !sclk_sync0 && sclk_sync1;

    // --------------------------------------------------------------------
    // Simple state machine : IDLE vs ACTIVE
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_ACTIVE = 2'b01
    } state_t;

    state_t state, next_state;

    always_comb begin
        case (state)
            S_IDLE:   next_state = (!cs_n_sync1) ? S_ACTIVE : S_IDLE;
            S_ACTIVE: next_state = ( cs_n_sync1) ? S_IDLE   : S_ACTIVE;
            default:  next_state = S_IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // --------------------------------------------------------------------
    // Shift register, bit counter and output logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;

    // default assignments
    assign valid = 1'b0;   // will be overridden in sequential block when needed

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // default: pulse valid low each cycle
            valid <= 1'b0;

            if (state == S_ACTIVE) begin
                if (sclk_rising) begin
                    // shift in new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync1};

                    if (bit_cnt == 3'd7) begin
                        // last bit received – capture byte and raise valid
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;
                        bit_cnt <= 3'd0;        // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // idle: clear counters and shift register
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end

endmodule
