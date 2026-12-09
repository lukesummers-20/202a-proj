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
    // 1.  Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1, sclk_sync, sclk_sync_prev;
    logic cs_n_sync0, cs_n_sync1, cs_n_sync;
    logic mosi_sync0, mosi_sync1, mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // initialise to known idle levels
            sclk_sync0      <= 1'b0;
            sclk_sync1      <= 1'b0;
            sclk_sync       <= 1'b0;
            sclk_sync_prev  <= 1'b0;
            cs_n_sync0      <= 1'b1;
            cs_n_sync1      <= 1'b1;
            cs_n_sync       <= 1'b1;
            mosi_sync0      <= 1'b0;
            mosi_sync1      <= 1'b0;
            mosi_sync       <= 1'b0;
        end else begin
            // double‑flop synchronizers
            sclk_sync0     <= sclk;
            sclk_sync1     <= sclk_sync0;
            sclk_sync      <= sclk_sync1;
            sclk_sync_prev <= sclk_sync;

            cs_n_sync0     <= cs_n;
            cs_n_sync1     <= cs_n_sync0;
            cs_n_sync      <= cs_n_sync1;

            mosi_sync0     <= mosi;
            mosi_sync1     <= mosi_sync0;
            mosi_sync      <= mosi_sync1;
        end
    end

    // Detect rising edge of the synchronized sclk
    logic sclk_rising;
    assign sclk_rising = sclk_sync & ~sclk_sync_prev;

    // ------------------------------------------------------------
    // 2.  State machine and data capture
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_RECV   = 2'b01
    } state_t;

    state_t                 state,      next_state;
    logic [2:0]             bit_cnt,    next_bit_cnt;   // 0..7
    logic [7:0]             shift_buf,  next_shift_buf;
    logic [7:0]             next_data;
    logic                   next_valid;

    // default combinational next‑state logic
    always_comb begin
        // defaults: hold current values
        next_state   = state;
        next_bit_cnt = bit_cnt;
        next_shift_buf = shift_buf;
        next_data    = data;
        next_valid   = 1'b0;

        case (state)
            S_IDLE: begin
                if (!cs_n_sync) begin               // CS asserted (active low)
                    next_state = S_RECV;
                    next_bit_cnt = 3'd0;
                end
            end

            S_RECV: begin
                if (cs_n_sync) begin                 // CS de‑asserted → abort byte
                    next_state = S_IDLE;
                end else if (sclk_rising) begin
                    // capture current MOSI bit into the proper position
                    next_shift_buf[7-bit_cnt] = mosi_sync;

                    if (bit_cnt == 3'd7) begin
                        // Complete byte received
                        next_valid   = 1'b1;               // one‑cycle pulse
                        next_data    = next_shift_buf;    // register the byte
                        next_bit_cnt = 3'd0;               // ready for next byte
                    end else begin
                        next_bit_cnt = bit_cnt + 3'd1;
                    end
                end
                // stay in RECV otherwise
            end

            default: begin
                next_state = S_IDLE;
            end
        endcase
    end

    // Sequential register update
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_buf  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            state      <= next_state;
            bit_cnt    <= next_bit_cnt;
            shift_buf  <= next_shift_buf;
            data       <= next_data;
            valid      <= next_valid;
        end
    end

endmodule
