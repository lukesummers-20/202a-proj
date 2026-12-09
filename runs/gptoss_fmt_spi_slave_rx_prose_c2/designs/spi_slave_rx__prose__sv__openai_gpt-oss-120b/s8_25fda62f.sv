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
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0   <= 1'b0;
            sclk_sync1   <= 1'b0;
            mosi_sync0   <= 1'b0;
            mosi_sync1   <= 1'b0;
            cs_n_sync0   <= 1'b1; // idle high
            cs_n_sync1   <= 1'b1;
        end else begin
            sclk_sync0   <= sclk;
            sclk_sync1   <= sclk_sync0;
            mosi_sync0   <= mosi;
            mosi_sync1   <= mosi_sync0;
            cs_n_sync0   <= cs_n;
            cs_n_sync1   <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // Edge detection for sclk (rising edge, mode 0)
    // ------------------------------------------------------------
    logic sclk_prev, sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_prev <= 1'b0;
        else
            sclk_prev <= sclk_sync1;
    end

    always_comb sclk_rising = sclk_sync1 && !sclk_prev;

    // ------------------------------------------------------------
    // Chip‑select synchronization (active low)
    // ------------------------------------------------------------
    logic cs_n_sync;
    assign cs_n_sync = cs_n_sync1;

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        IDLE = 1'b0,
        RECV = 1'b1
    } state_t;

    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        case (state)
            IDLE:   next_state = (!cs_n_sync) ? RECV : IDLE;
            RECV:   next_state = ( cs_n_sync) ? IDLE : RECV;
            default: next_state = IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Reception logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0..7
    logic [7:0] shift_reg;        // shift register for incoming byte

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default assignments
            valid <= 1'b0;

            if (state == RECV) begin
                if (sclk_rising && !cs_n_sync) begin
                    // Shift in incoming bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync1};

                    if (bit_cnt == 3'd7) begin
                        // Last bit received: capture byte and pulse valid
                        data  <= {shift_reg[6:0], mosi_sync1};
                        valid <= 1'b1;
                        bit_cnt <= 3'd0; // ready for next byte if cs_n stays low
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end else begin
                // IDLE – clear counter and shift register
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end
endmodule
