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
    // 1. Synchronize asynchronous inputs to clk domain
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b11; // cs_n inactive (high) after reset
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

    // Edge detection for sclk (after synchronization)
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[1] & ~sclk_sync[0];

    // Active‑low chip‑select, also after synchronization
    logic cs_active;
    assign cs_active = ~cs_n_sync[1];

    // ------------------------------------------------------------
    // 2. State machine: IDLE -> RECEIVE while cs_n is low
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE    = 2'b00,
        S_RECEIVE = 2'b01
    } state_t;

    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:
                if (cs_active)
                    next_state = S_RECEIVE;
            S_RECEIVE:
                if (!cs_active)
                    next_state = S_IDLE;
            default: next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 3. Shift register, bit counter, data/valid output logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0..7
    logic [7:0] shift_reg;
    logic [7:0] data_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data_reg  <= 8'd0;
            valid_reg <= 1'b0;
        end else begin
            // default: de‑assert valid each cycle
            valid_reg <= 1'b0;

            case (state)
                S_IDLE: begin
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;
                end

                S_RECEIVE: begin
                    if (sclk_rising && cs_active) begin
                        // Shift in new bit (MSB first)
                        shift_reg <= {mosi_sync[1], shift_reg[7:1]};

                        if (bit_cnt == 3'd7) begin
                            // Received the 8th bit – capture byte & pulse valid
                            data_reg  <= {mosi_sync[1], shift_reg[7:1]};
                            valid_reg <= 1'b1;
                            bit_cnt   <= 3'd0; // ready for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // 4. Assign outputs
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
