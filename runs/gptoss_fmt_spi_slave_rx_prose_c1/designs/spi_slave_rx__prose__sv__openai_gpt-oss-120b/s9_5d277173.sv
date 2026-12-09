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
    // 1. Synchronizers for asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_sync;
    logic [1:0] mosi_sync;

    // 2. Edge detection (derived from synchronized signals)
    logic sclk_rising;
    logic cs_active;
    logic cs_falling;

    // 3. Receiver state machine
    typedef enum logic [0:0] {
        ST_IDLE,
        ST_ACTIVE
    } state_t;

    state_t       state, next_state;
    logic [2:0]  bit_cnt,   next_cnt;        // counts 0‑7
    logic [7:0]  shift_reg, next_shift;     // shift register for incoming bits
    logic [7:0]  next_data;                // data to load on valid
    logic        next_valid;               // pulse indicating new byte

    // --------------------------------------------------------------------
    // Combinational logic: next‑state and next‑data calculations
    // --------------------------------------------------------------------
    assign cs_active   = (cs_sync[0] == 1'b0);                                   // cs_n low -> active
    assign cs_falling  = (cs_sync[1] == 1'b1) && (cs_sync[0] == 1'b0);           // high→low transition
    assign sclk_rising = (sclk_sync[1] == 1'b0) && (sclk_sync[0] == 1'b1);      // rising edge

    always_comb begin
        // defaults
        next_state = state;
        next_cnt   = bit_cnt;
        next_shift = shift_reg;
        next_data  = data;
        next_valid = 1'b0;

        case (state)
            ST_IDLE: begin
                if (cs_falling) begin
                    next_state = ST_ACTIVE;
                    next_cnt   = 3'd0;
                    next_shift = 8'd0;
                end
            end
            ST_ACTIVE: begin
                if (!cs_active) begin                     // CS released -> go idle
                    next_state = ST_IDLE;
                    next_cnt   = 3'd0;
                    next_shift = 8'd0;
                end
                else if (sclk_rising) begin               // Sample MOSI on SCLK rising edge
                    next_shift = {shift_reg[6:0], mosi_sync[0]};
                    if (bit_cnt == 3'd7) begin            // 8th bit captured
                        next_data  = next_shift;          // complete byte
                        next_valid = 1'b1;                // single‑cycle pulse
                        next_cnt   = 3'd0;                // prepare for next byte
                    end
                    else begin
                        next_cnt = bit_cnt + 1;
                    end
                end
            end
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic: registers and synchronizers
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset synchronizers
            sclk_sync <= 2'b00;
            cs_sync   <= 2'b11;   // cs_n = high (idle)
            mosi_sync <= 2'b00;

            // reset state machine
            state     <= ST_IDLE;
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end
        else begin
            // 1. Synchronize incoming SPI signals
            sclk_sync <= {sclk_sync[0], sclk};
            cs_sync   <= {cs_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};

            // 2. Update state machine and data handling
            state     <= next_state;
            bit_cnt   <= next_cnt;
            shift_reg <= next_shift;
            data      <= next_data;
            valid     <= next_valid;
        end
    end

endmodule
