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
    // 1. Synchronise asynchronous inputs to the clk domain
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            cs_sync   <= 2'b11;          // cs_n inactive (high)
            mosi_sync <= 2'b00;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0],   cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // Edge detection (after synchronization)
    logic sclk_rising; assign sclk_rising = sclk_sync[1] && !sclk_sync[0];
    logic cs_active; assign cs_active = ~cs_sync[1];      // active‑low chip‑select

    // ------------------------------------------------------------
    // 2. State machine: IDLE ↔ RECEIVING
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_RX   = 2'b01
    } state_t;

    state_t state, nxt_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= nxt_state;
    end

    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE: if (cs_active)            nxt_state = S_RX;
            S_RX:   if (!cs_active)           nxt_state = S_IDLE;
            default:                           nxt_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 3. Bit counter, shift register and output generation
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0‑7 bits received
    logic [7:0] shift_reg;     // temporary shift register
    logic [7:0] data_reg;      // latched output byte
    logic       valid_reg;     // pulse when a byte is complete

    // default reset values
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // Default: no pulse
            valid_reg <= 1'b0;

            // When chip‑select is de‑asserted, discard partial byte
            if (!cs_active) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else if (state == S_RX && sclk_rising) begin
                // Capture incoming bit
                shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                // When this is the 8th bit (bit_cnt == 7 before increment)
                if (bit_cnt == 3'd7) begin
                    data_reg  <= {shift_reg[6:0], mosi_sync[1]};
                    valid_reg <= 1'b1;
                    bit_cnt   <= 3'd0;          // ready for next byte
                end else begin
                    bit_cnt <= bit_cnt + 3'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------
    // 4. Assign outputs
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
