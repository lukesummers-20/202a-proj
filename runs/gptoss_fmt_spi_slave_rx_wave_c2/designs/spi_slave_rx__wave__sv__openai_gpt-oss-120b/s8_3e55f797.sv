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
    // Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;
    logic mosi_sync_0, mosi_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0   <= 1'b0;
            sclk_sync_1   <= 1'b0;
            cs_n_sync_0   <= 1'b1;   // cs_n idle high
            cs_n_sync_1   <= 1'b1;
            mosi_sync_0   <= 1'b0;
            mosi_sync_1   <= 1'b0;
        end else begin
            // two‑stage synchronizer each
            sclk_sync_0   <= sclk;
            sclk_sync_1   <= sclk_sync_0;
            cs_n_sync_0   <= cs_n;
            cs_n_sync_1   <= cs_n_sync_0;
            mosi_sync_0   <= mosi;
            mosi_sync_1   <= mosi_sync_0;
        end
    end

    // --------------------------------------------------------------------
    // State machine – idle when CS_N is high, active when low
    // --------------------------------------------------------------------
    typedef enum logic [0:0] {
        ST_IDLE   = 1'b0,
        ST_ACTIVE = 1'b1
    } state_t;

    logic        cs_active;          // low‑active chip‑select (after sync)
    state_t      state, next_state;

    assign cs_active = ~cs_n_sync_0;

    always_comb begin
        case (state)
            ST_IDLE:   next_state = cs_active ? ST_ACTIVE : ST_IDLE;
            ST_ACTIVE: next_state = cs_active ? ST_ACTIVE : ST_IDLE;
            default:   next_state = ST_IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= ST_IDLE;
        else
            state <= next_state;
    end

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;          // 0‑7
    logic       sclk_rising;

    // Detect rising edge of the synchronized SCLK
    assign sclk_rising =  sclk_sync_0 & ~sclk_sync_1;

    // Default pulse width for valid
    logic valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg   <= 8'h00;
            bit_cnt     <= 3'd0;
            data        <= 8'h00;
            valid_reg   <= 1'b0;
        end else begin
            // Default: no pulse
            valid_reg   <= 1'b0;

            if (state == ST_IDLE) begin
                // Chip not selected – reset reception logic
                shift_reg <= 8'h00;
                bit_cnt   <= 3'd0;
            end else begin // ST_ACTIVE
                if (sclk_rising) begin
                    // Shift in new bit (MSB first)
                    logic [7:0] new_shift;
                    new_shift = {shift_reg[6:0], mosi_sync_0};
                    shift_reg <= new_shift;

                    if (bit_cnt == 3'd7) begin
                        // Full byte received
                        data      <= new_shift;
                        valid_reg <= 1'b1;      // one‑cycle pulse
                        bit_cnt   <= 3'd0;      // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1;
                    end
                end
            end
        end
    end

    assign valid = valid_reg;

endmodule
