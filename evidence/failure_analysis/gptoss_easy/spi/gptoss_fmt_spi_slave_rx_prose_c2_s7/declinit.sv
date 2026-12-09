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
    // Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    // Edge detection (rising edge of sclk in clk domain)
    logic sclk_rising;
    assign sclk_rising = sclk_sync_1 & ~sclk_sync_0;

    // ------------------------------------------------------------
    // State machine definition
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        ST_IDLE   = 1'b0,
        ST_ACTIVE = 1'b1
    } state_t;

    state_t state, state_nxt;

    // Bit counter (0‑7)
    logic [2:0] bit_cnt, bit_cnt_nxt;

    // Shift register for incoming bits
    logic [7:0] shift_reg, shift_reg_nxt;

    // Output registers (registered)
    logic [7:0] data_nxt;
    logic       valid_nxt;

    // ------------------------------------------------------------
    // Sequential logic (registers, synchronizers, state updates)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronizers reset
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1;
            cs_n_sync_1 <= 1'b1;

            // state machine reset
            state      <= ST_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // input synchronization
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;

            // state machine registers
            state     <= state_nxt;
            bit_cnt   <= bit_cnt_nxt;
            shift_reg <= shift_reg_nxt;
            data      <= data_nxt;
            valid     <= valid_nxt;
        end
    end

    // ------------------------------------------------------------
    // Combinational logic: next‑state and output generation
    // ------------------------------------------------------------
    always_comb begin
        // Default: hold current values
        state_nxt     = state;
        bit_cnt_nxt   = bit_cnt;
        shift_reg_nxt = shift_reg;
        data_nxt      = data;
        valid_nxt     = 1'b0;   // pulse default low

        // Local copies of synchronized signals
        logic cs_active; assign cs_active = ~cs_n_sync_1;   // chip‑select asserted (low)
        logic cs_inactive; assign cs_inactive = cs_n_sync_1;   // chip‑select de‑asserted (high)

        case (state)
            ST_IDLE: begin
                if (cs_active) begin
                    state_nxt     = ST_ACTIVE;
                    bit_cnt_nxt   = 3'd0;
                    shift_reg_nxt = 8'd0;
                end
            end

            ST_ACTIVE: begin
                if (cs_inactive) begin
                    // Return to idle when CS is released
                    state_nxt     = ST_IDLE;
                    bit_cnt_nxt   = 3'd0;
                    shift_reg_nxt = 8'd0;
                end else if (sclk_rising) begin
                    // Capture MOSI on rising edge of SCLK
                    shift_reg_nxt = {shift_reg[6:0], mosi_sync_1};
                    bit_cnt_nxt   = bit_cnt + 3'd1;

                    if (bit_cnt == 3'd7) begin
                        // Full byte received
                        data_nxt      = {shift_reg[6:0], mosi_sync_1};
                        valid_nxt     = 1'b1;      // one‑cycle pulse
                        bit_cnt_nxt   = 3'd0;      // start next byte
                        shift_reg_nxt = 8'd0;
                    end
                end
            end

            default: begin
                // Should never happen
                state_nxt = ST_IDLE;
            end
        endcase
    end

endmodule
