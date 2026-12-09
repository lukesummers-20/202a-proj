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
    // Types
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_ACTIVE = 2'b01
    } state_t;

    // ------------------------------------------------------------
    // Registers
    // ------------------------------------------------------------
    state_t               state, next_state;
    logic [1:0]           sclk_sync;
    logic [1:0]           mosi_sync;
    logic [1:0]           cs_sync;
    logic [7:0]          shift_reg;
    logic [2:0]           bit_cnt;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        case (state)
            S_IDLE:   next_state = (!cs_sync[0]) ? S_ACTIVE : S_IDLE;
            S_ACTIVE: next_state =  cs_sync[0]  ? S_IDLE   : S_ACTIVE;
            default:  next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous reset (synchronous to clk)
            sclk_sync  <= 2'b0;
            mosi_sync  <= 2'b0;
            cs_sync    <= 2'b11;   // cs_n high (inactive)
            state      <= S_IDLE;
            shift_reg  <= 8'b0;
            bit_cnt    <= 3'd0;
            data       <= 8'b0;
            valid      <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // Synchronize async inputs
            // ----------------------------------------------------------------
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_sync   <= {cs_sync[0], cs_n};

            // Default pulse
            valid <= 1'b0;

            // Detect rising edge of the synchronized SCLK
            logic sclk_rising;
            sclk_rising = !sclk_sync[0] && sclk_sync[1];

            // ----------------------------------------------------------------
            // FSM operation
            // ----------------------------------------------------------------
            case (state)
                S_IDLE: begin
                    // Idle – clear bit counter
                    bit_cnt   <= 3'd0;
                    // shift_reg can retain previous value
                end

                S_ACTIVE: begin
                    if (sclk_rising) begin
                        // Shift in the new bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync[0]};
                        if (bit_cnt == 3'd7) begin
                            // Complete byte received
                            data  <= {shift_reg[6:0], mosi_sync[0]};
                            valid <= 1'b1;
                            bit_cnt <= 3'd0;   // ready for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end
            endcase

            // Update state register
            state <= next_state;
        end
    end
endmodule
