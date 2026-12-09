module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active‑low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master‑out slave‑in data
    input  logic       cs_n,   // active‑low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one‑clk‑cycle pulse when data is updated
);

    // --------------------------------------------------------------------
    // 1. Synchronise asynchronous inputs (two‑stage synchroniser)
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic cs_n_sync0, cs_n_sync1;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;
            cs_n_sync1 <= 1'b1;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;
            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // --------------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge)
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync1 && !sclk_sync0;

    // --------------------------------------------------------------------
    // 3. State machine for reception
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_RX
    } sm_state_t;

    sm_state_t state, next_state;
    logic [2:0] bit_cnt, next_bit_cnt;          // counts bits 0‑7
    logic [7:0] shift_reg, next_shift_reg;      // shift register assembling the byte
    logic [7:0] next_data;
    logic       next_valid;

    // combinational next‑state logic
    always_comb begin
        // defaults: stay in current condition
        next_state    = state;
        next_bit_cnt  = bit_cnt;
        next_shift_reg = shift_reg;
        next_data     = data;
        next_valid    = 1'b0;

        case (state)
            S_IDLE: begin
                // chip select asserted (active low) → start reception
                if (!cs_n_sync1) begin
                    next_state     = S_RX;
                    next_bit_cnt   = 3'd0;
                    next_shift_reg = 8'd0;
                end
            end

            S_RX: begin
                // chip select de‑asserted → abort current byte
                if (cs_n_sync1) begin
                    next_state     = S_IDLE;
                    next_bit_cnt   = 3'd0;
                    next_shift_reg = 8'd0;
                end
                // Sample on each rising edge of sclk while cs_n is low
                else if (sclk_rising) begin
                    // Shift in MSB first: new bit becomes bit[7], others shift right
                    logic [7:0] shifted; assign shifted = {shift_reg[6:0], mosi_sync1};
                    next_shift_reg = shifted;

                    if (bit_cnt == 3'd7) begin
                        // Byte complete – present it and generate a pulse
                        next_data  = shifted;
                        next_valid = 1'b1;
                        // Remain in RX for the next byte, reset counter
                        next_bit_cnt = 3'd0;
                    end else begin
                        next_bit_cnt = bit_cnt + 1;
                    end
                end
            end
        endcase
    end

    // sequential state / data update
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            state      <= next_state;
            bit_cnt    <= next_bit_cnt;
            shift_reg  <= next_shift_reg;
            data       <= next_data;
            valid      <= next_valid;
        end
    end

endmodule
