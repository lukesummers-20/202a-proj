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
    // Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0,  mosi_sync_1;
    logic cs_n_sync_0,  cs_n_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0; sclk_sync_1 <= 1'b0;
            mosi_sync_0  <= 1'b0; mosi_sync_1  <= 1'b0;
            cs_n_sync_0  <= 1'b1; cs_n_sync_1  <= 1'b1;
        end else begin
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0  <= mosi;
            mosi_sync_1  <= mosi_sync_0;

            cs_n_sync_0  <= cs_n;
            cs_n_sync_1  <= cs_n_sync_0;
        end
    end

    // ------------------------------------------------------------
    // Derived control signals
    // ------------------------------------------------------------
    logic cs_active;          // asserted when cs_n is low (chip selected)
    logic sclk_rising;        // rising edge of the synchronized sclk while selected

    assign cs_active    = ~cs_n_sync_1;                         // active‑low chip‑select
    assign sclk_rising = ( ~sclk_sync_1 && sclk_sync_0 ) && cs_active; // edge detect

    // ------------------------------------------------------------
    // State machine definition
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE   = 2'b00,
        RECEIVE= 2'b01
    } state_t;

    state_t   cur_state, nxt_state;

    // ------------------------------------------------------------
    // Counters / registers
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;       // shift register for incoming bits
    logic [7:0] data_reg;         // latched output byte
    logic       valid_reg;       // pulse when a byte is ready

    // ------------------------------------------------------------
    // Sequential logic: state, counters, shift register, output latch
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cur_state <= IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            cur_state <= nxt_state;

            // Default: no valid pulse
            valid_reg <= 1'b0;

            // State‑dependent behaviour
            case (cur_state)
                IDLE: begin
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;
                end
                RECEIVE: begin
                    if (sclk_rising) begin
                        // shift in the new MOSI bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync_1};

                        if (bit_cnt == 3'd7) begin
                            // Completed a byte
                            data_reg  <= {shift_reg[6:0], mosi_sync_1};
                            valid_reg <= 1'b1;           // one‑cycle pulse
                            bit_cnt   <= 3'd0;           // start next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
                default: begin
                    // Should never happen
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        case (cur_state)
            IDLE:   nxt_state = cs_active ? RECEIVE : IDLE;
            RECEIVE: nxt_state = cs_active ? RECEIVE : IDLE;
            default: nxt_state = IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
