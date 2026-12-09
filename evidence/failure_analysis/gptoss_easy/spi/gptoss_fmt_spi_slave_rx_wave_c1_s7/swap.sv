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
    // Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        sclk_sync[0] <= sclk;
        sclk_sync[1] <= sclk_sync[0];

        cs_n_sync[0] <= cs_n;
        cs_n_sync[1] <= cs_n_sync[0];

        mosi_sync[0] <= mosi;
        mosi_sync[1] <= mosi_sync[0];
    end

    // --------------------------------------------------------------------
    // Edge detection (rising edge of sclk) and chip‑select status
    // --------------------------------------------------------------------
    logic sclk_rising;
    logic cs_active;

    assign sclk_rising =  !sclk_sync[1] && sclk_sync[0];
    assign cs_active   = !cs_n_sync[1];      // active‑low chip select

    // --------------------------------------------------------------------
    // Simple state machine to track idle / receiving
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_RX   = 2'd1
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
            S_IDLE: if (cs_active) next_state = S_RX;
            S_RX:   if (!cs_active) next_state = S_IDLE;
            default: next_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Receive shift register, bit counter and byte‑ready pulse
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;       // counts 0..7
    logic       byte_ready;   // one‑cycle pulse when a full byte is captured

    // Output registers
    logic [7:0] data_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            byte_ready <= 1'b0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // Default assignments
            byte_ready <= 1'b0;

            if (state == S_RX) begin
                if (sclk_rising) begin
                    // Shift in new bit (MSB first)
                    shift_reg <= {mosi_sync[1], shift_reg[7:1]};

                    if (bit_cnt == 3'd7) begin
                        // Last bit of the byte received
                        byte_ready <= 1'b1;
                        bit_cnt    <= 3'd0;    // prepare for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end
            end else begin               // S_IDLE
                shift_reg <= 8'd0;
                bit_cnt   <= 3'd0;
            end

            // Generate data and valid outputs
            if (byte_ready) begin
                data_reg  <= shift_reg;   // capture the completed byte
                valid_reg <= 1'b1;
            end else begin
                valid_reg <= 1'b0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
