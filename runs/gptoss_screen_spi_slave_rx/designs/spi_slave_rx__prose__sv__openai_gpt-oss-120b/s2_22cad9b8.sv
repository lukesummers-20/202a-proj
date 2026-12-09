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
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b11; // cs_n is inactive high
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // --------------------------------------------------------------------
    // Edge detection and control signals
    // --------------------------------------------------------------------
    logic sclk_rise;
    logic cs_active; // asserted when chip select is low (active)

    assign sclk_rise =  sclk_sync[1] & ~sclk_sync[0];
    assign cs_active  = ~cs_n_sync[1];

    // --------------------------------------------------------------------
    // State machine definition
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_RX   = 2'b01
    } state_t;

    state_t     state, next_state;

    // --------------------------------------------------------------------
    // Receiver registers
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // counts 0‑7

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    // --------------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: if (cs_active)               next_state = S_RX;
            S_RX:   if (!cs_active)               next_state = S_IDLE;
            default:                               next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            state <= next_state;

            // Default assignments
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    // Ensure clean state while idle
                    shift_reg <= 8'd0;
                    bit_cnt   <= 3'd0;
                end

                S_RX: begin
                    if (sclk_rise) begin
                        // Shift in the new bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                        if (bit_cnt == 3'd7) begin
                            // Byte complete
                            data    <= {shift_reg[6:0], mosi_sync[1]};
                            valid   <= 1'b1;
                            bit_cnt <= 3'd0; // ready for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
            endcase
        end
    end

endmodule
