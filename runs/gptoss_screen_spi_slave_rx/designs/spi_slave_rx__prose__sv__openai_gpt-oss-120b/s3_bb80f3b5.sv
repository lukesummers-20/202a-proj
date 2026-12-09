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
    // 1. Synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_sync0  , cs_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_sync0   <= 1'b1;   // cs_n idle high
            cs_sync1   <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_sync0   <= cs_n;
            cs_sync1   <= cs_sync0;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection (in clk domain)
    // ------------------------------------------------------------
    logic sclk_prev;
    logic cs_prev;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_prev <= 1'b0;
            cs_prev   <= 1'b1;   // idle high
        end else begin
            sclk_prev <= sclk_sync1;
            cs_prev   <= cs_sync1;
        end
    end

    // Rising edge of SCLK
    logic sclk_rise;
    assign sclk_rise = sclk_sync1 & ~sclk_prev;

    // Chip‑select transitions
    logic cs_fall; // high → low (transaction start)
    logic cs_rise; // low  → high (transaction end)
    assign cs_fall = cs_prev & ~cs_sync1;
    assign cs_rise = ~cs_prev & cs_sync1;

    // ------------------------------------------------------------
    // 3. Simple state machine: IDLE ↔ ACTIVE
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE  = 2'b00,
        S_ACTIVE= 2'b01
    } state_t;

    state_t state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:  if (cs_fall) next_state = S_ACTIVE;
            S_ACTIVE: if (cs_rise) next_state = S_IDLE;
            default: next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 4. Capture logic
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;       // counts 0‑7
    logic [7:0] shift_reg;     // shift register for incoming byte

    // Sequential block: state, counters, shift register, output data/valid
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            state <= next_state;

            // Default: no pulse on valid
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    // Nothing to do while idle; shift_reg cleared on start edge
                end
                S_ACTIVE: begin
                    if (cs_rise) begin
                        // Transaction aborted – clear counter & shift register
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end else if (sclk_rise) begin
                        // Sample MOSI on each rising edge of SCLK
                        shift_reg <= {mosi_sync1, shift_reg[7:1]};

                        if (bit_cnt == 3'd7) begin
                            // Received full byte
                            data   <= {mosi_sync1, shift_reg[7:1]};
                            valid  <= 1'b1;
                            bit_cnt <= 3'd0;          // ready for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
            endcase

            // When a new transaction starts, reset counter and shift register
            if (cs_fall) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end
endmodule
