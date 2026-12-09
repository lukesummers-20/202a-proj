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
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // cs_n idle high (inactive)
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // Edge detection (after synchronization)
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0];

    // Active‑low chip‑select (synchronised)
    logic cs_n_active;
    assign cs_n_active = !cs_n_sync[1];

    // ------------------------------------------------------------
    // 2. State machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE    = 2'b00,
        S_RECEIVE = 2'b01
    } state_t;

    state_t state, next_state;

    // Next‑state combinational logic
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:    if (cs_n_active)        next_state = S_RECEIVE;
            S_RECEIVE: if (!cs_n_active)       next_state = S_IDLE;
            default:   next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 3. Data path: shift register, bit counter, valid generation
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;   // counts 0..7

    // Default assignments
    logic         valid_next;
    logic [7:0]   data_next;
    logic [7:0]   shift_next;

    // Combinational next values
    always_comb begin
        // default: keep previous values
        valid_next = 1'b0;
        data_next  = data;
        shift_next = shift_reg;

        if (state == S_RECEIVE && sclk_rising) begin
            shift_next = {shift_reg[6:0], mosi_sync[1]};

            if (bit_cnt == 3'd7) begin
                // byte complete
                data_next  = shift_next;
                valid_next = 1'b1;
            end
        end
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            state   <= next_state;
            valid   <= valid_next;
            data    <= data_next;
            shift_reg <= shift_next;

            // Bit counter handling
            if (state == S_RECEIVE && sclk_rising) begin
                if (bit_cnt == 3'd7) begin
                    bit_cnt <= 3'd0;   // start next byte immediately
                end else begin
                    bit_cnt <= bit_cnt + 1;
                end
            end else if (next_state == S_IDLE) begin
                // cs_n went high – discard partial byte
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end

endmodule
