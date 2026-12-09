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
    // Synchronize asynchronous inputs into the clk domain
    // ------------------------------------------------------------
    logic cs_sync0, cs_sync1;
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs_sync0   <= 1'b0;
            cs_sync1   <= 1'b0;
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
        end else begin
            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;
            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // ------------------------------------------------------------
    // Edge detection for the synchronized SPI clock
    // ------------------------------------------------------------
    logic sclk_sync_curr, sclk_sync_prev;
    logic sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_curr <= 1'b0;
            sclk_sync_prev <= 1'b0;
        end else begin
            sclk_sync_curr <= sclk_sync1;
            sclk_sync_prev <= sclk_sync_curr;
        end
    end

    assign sclk_rising = sclk_sync_curr & ~sclk_sync_prev;

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE = 1'b0,
        S_RECV = 1'b1
    } state_t;

    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= S_IDLE;
        end else begin
            state <= next_state;
        end
    end

    // ------------------------------------------------------------
    // Receiver logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;        // counts 0..7
    logic [7:0] shift_reg;      // shift register for incoming bits

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // default valid pulse low
            valid <= 1'b0;

            // state transition logic
            case (state)
                S_IDLE: begin
                    // cs_n high (inactive)
                    if (!cs_sync1) begin
                        next_state = S_RECV;
                    end else begin
                        next_state = S_IDLE;
                    end

                    // idle clears counters and shift register
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;
                end

                S_RECV: begin
                    // stay in RECV while cs remains low
                    if (cs_sync1) begin
                        next_state = S_IDLE;
                    end else begin
                        next_state = S_RECV;
                    end

                    // capture on each detected rising edge of sclk
                    if (sclk_rising) begin
                        logic [7:0] shift_next; assign shift_next = {shift_reg[6:0], mosi_sync1};

                        shift_reg <= shift_next;

                        if (bit_cnt == 3'd7) begin
                            // completed a byte
                            data  <= shift_next;
                            valid <= 1'b1;
                            bit_cnt <= 3'd0;           // ready for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end

                default: begin
                    next_state = S_IDLE;
                end
            endcase
        end
    end

endmodule
