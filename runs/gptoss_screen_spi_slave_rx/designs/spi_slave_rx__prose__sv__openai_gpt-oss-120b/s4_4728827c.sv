module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (as asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // --------------------------------------------------------------------
    // Synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic sclk_meta, sclk_sync, sclk_sync_d;
    logic mosi_meta, mosi_sync;
    logic cs_n_meta, cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_meta   <= 1'b0;
            sclk_sync   <= 1'b0;
            sclk_sync_d <= 1'b0;
            mosi_meta   <= 1'b0;
            mosi_sync   <= 1'b0;
            cs_n_meta   <= 1'b1;  // cs_n is idle high
            cs_sync     <= 1'b1;
        end else begin
            // sclk synchronizer (2‑stage)
            sclk_meta   <= sclk;
            sclk_sync   <= sclk_meta;
            sclk_sync_d <= sclk_sync;

            // mosi synchronizer (2‑stage)
            mosi_meta   <= mosi;
            mosi_sync   <= mosi_meta;

            // cs_n synchronizer (2‑stage)
            cs_n_meta   <= cs_n;
            cs_sync     <= cs_n_meta;
        end
    end

    // --------------------------------------------------------------------
    // Edge detection and control signals
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync && !sclk_sync_d;   // one‑cycle pulse

    logic cs_active;          // high when CS is asserted (active low)
    assign cs_active = ~cs_sync;

    // --------------------------------------------------------------------
    // State machine (IDLE / RECEIVE)
    // --------------------------------------------------------------------
    typedef enum logic [0:0] {
        IDLE,
        RECEIVE
    } spi_state_t;

    spi_state_t state, next_state;

    always_comb begin
        case (state)
            IDLE:    next_state = cs_active ? RECEIVE : IDLE;
            RECEIVE: next_state = cs_active ? RECEIVE : IDLE;
            default: next_state = IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // --------------------------------------------------------------------
    // Bit counter and shift register
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;        // shift register for incoming bits
    logic       byte_done;        // pulses when a full byte has been received

    // Next‑state combinatorial logic
    logic [2:0] bit_cnt_next;
    logic [7:0] shift_reg_next;
    logic       byte_done_next;

    always_comb begin
        // Default assignments
        bit_cnt_next   = bit_cnt;
        shift_reg_next = shift_reg;
        byte_done_next = 1'b0;

        if (state == RECEIVE) begin
            if (sclk_rising) begin
                // Shift in the new bit (MSB first)
                shift_reg_next = {shift_reg[6:0], mosi_sync};

                if (bit_cnt == 3'd7) begin
                    // Completed 8 bits
                    byte_done_next = 1'b1;
                    bit_cnt_next   = 3'd0;   // prepare for next byte
                end else begin
                    bit_cnt_next = bit_cnt + 3'd1;
                end
            end
        end else begin
            // In IDLE state we clear the counter
            bit_cnt_next = 3'd0;
        end
    end

    // Sequential update of counter and shift register
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
        end else begin
            bit_cnt   <= bit_cnt_next;
            shift_reg <= shift_reg_next;
        end
    end

    // --------------------------------------------------------------------
    // Output data and valid pulse
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data  <= 8'd0;
            valid <= 1'b0;
        end else begin
            if (byte_done_next) begin
                data  <= shift_reg_next; // captured byte
                valid <= 1'b1;
            end else begin
                valid <= 1'b0;
            end
        end
    end

endmodule
