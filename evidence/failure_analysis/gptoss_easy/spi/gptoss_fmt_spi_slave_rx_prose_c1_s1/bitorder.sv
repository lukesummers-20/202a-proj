module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // -----------------------------------------------------------------
    // Synchronizers for asynchronous inputs
    // -----------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    // Double‑flop synchronizers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_sync   <= 2'b0;
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0],   cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // -----------------------------------------------------------------
    // Edge detection and control signals (in clk domain)
    // -----------------------------------------------------------------
    logic sclk_rising;
    logic cs_active;          // low‑active chip‑select asserted

    assign sclk_rising =  sclk_sync[1] && !sclk_sync[0];
    assign cs_active   = !cs_sync[1];

    // -----------------------------------------------------------------
    // State machine definition
    // -----------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE   = 1'b0,
        S_ACTIVE = 1'b1
    } state_t;

    state_t state, next_state;

    // -----------------------------------------------------------------
    // Counters and shift register
    // -----------------------------------------------------------------
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] shift_reg;     // assembling the received byte

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // default pulse de‑assertion
            valid <= 1'b0;

            // state transition
            state <= next_state;

            case (state)
                S_IDLE: begin
                    if (cs_active) begin
                        // start of a transfer
                        next_state <= S_ACTIVE;
                        bit_cnt    <= 3'd0;
                        shift_reg  <= 8'd0;
                    end else begin
                        next_state <= S_IDLE;
                    end
                end

                S_ACTIVE: begin
                    if (!cs_active) begin
                        // chip‑select released – go idle and clear
                        next_state <= S_IDLE;
                        bit_cnt    <= 3'd0;
                        shift_reg  <= 8'd0;
                    end else if (sclk_rising) begin
                        // sample MOSI on SPI rising edge
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                        if (bit_cnt == 3'd7) begin
                            // byte complete
                            data      <= {shift_reg[6:0], mosi_sync[1]};
                            valid     <= 1'b1;
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'd0; // prepare for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end

                        next_state <= S_ACTIVE;
                    end else begin
                        // no edge, stay in current state
                        next_state <= S_ACTIVE;
                    end
                end

                default: begin
                    next_state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
