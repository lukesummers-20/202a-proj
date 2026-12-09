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
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b0;
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];
        end
    end

    // Edge detection (after synchronization)
    logic sclk_rising;
    assign sclk_rising = (!sclk_sync[1] && sclk_sync[0]);

    // Chip‑select active (low)
    logic cs_active;
    assign cs_active = !cs_n_sync[1];

    // ------------------------------------------------------------
    // State machine
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE,
        S_ACTIVE
    } state_e;

    state_e   state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:   if (cs_active)          next_state = S_ACTIVE;
            S_ACTIVE: if (!cs_active)         next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Byte assembly & valid pulse generation
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // counts 0‑7

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            shift_reg <= 8'b0;
            bit_cnt   <= 3'd0;
            data      <= 8'b0;
            valid     <= 1'b0;
        end else begin
            state <= next_state;

            // default pulse width
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    // stay idle; nothing to do
                end
                S_ACTIVE: begin
                    if (!cs_active) begin
                        // CS de‑asserted mid‑byte : discard partial byte
                        bit_cnt   <= 3'd0;
                    end else if (sclk_rising) begin
                        // shift in new bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                        if (bit_cnt == 3'd7) begin
                            // full byte received
                            data  <= {shift_reg[6:0], mosi_sync[1]};
                            valid <= 1'b1;
                            bit_cnt <= 3'd0; // prepare for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end
                default: ; // never
            endcase
        end
    end

endmodule
