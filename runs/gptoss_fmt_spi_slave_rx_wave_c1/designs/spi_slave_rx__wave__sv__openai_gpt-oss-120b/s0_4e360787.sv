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
    // 1. Synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            cs_sync   <= 2'b11; // cs_n high (inactive)
            mosi_sync <= 2'b00;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            cs_sync[0]   <= cs_n;
            cs_sync[1]   <= cs_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];
        end
    end

    // Edge detection after synchronization
    logic sclk_rising;
    assign sclk_rising = (~sclk_sync[0]) & sclk_sync[1];

    // Active‑low chip‑select (synchronised)
    logic cs_active;
    assign cs_active = ~cs_sync[1];

    // --------------------------------------------------------------------
    // 2. State machine: IDLE / ACTIVE
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_ACTIVE
    } state_t;

    state_t state, nxt_state;

    // --------------------------------------------------------------------
    // 3. Data handling registers
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;        // counts 0‑7
    logic [7:0] shift_reg;      // shift register for incoming bits
    logic       byte_ready;     // single‑cycle flag that a byte was completed

    // --------------------------------------------------------------------
    // 4. Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
            byte_ready <= 1'b0;
        end else begin
            // default values
            valid      <= 1'b0;
            byte_ready <= 1'b0;
            state      <= nxt_state;

            case (state)
                S_IDLE: begin
                    if (cs_active) begin
                        // CS asserted – start a new transaction
                        nxt_state <= S_ACTIVE;
                        bit_cnt   <= 3'd0;
                    end else begin
                        nxt_state <= S_IDLE;
                    end
                end

                S_ACTIVE: begin
                    if (!cs_active) begin
                        // CS de‑asserted – abort any partial byte
                        nxt_state <= S_IDLE;
                        bit_cnt   <= 3'd0;
                    end else if (sclk_rising) begin
                        // Sample MOSI on the rising edge of SCLK
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                        if (bit_cnt == 3'd7) begin
                            // Completed a full byte
                            data       <= {shift_reg[6:0], mosi_sync[1]};
                            byte_ready <= 1'b1;
                            bit_cnt    <= 3'd0; // prepare for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end

                default: begin
                    nxt_state <= S_IDLE;
                end
            endcase

            // Generate a one‑cycle valid pulse after a byte is ready
            if (byte_ready) begin
                valid <= 1'b1;
            end
        end
    end

endmodule
