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
    logic       mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 1'b0;
            cs_n_sync <= 2'b11; // cs_n inactive (high)
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync    <= mosi;

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // Edge and level detectors in the clk domain
    logic sclk_rising;
    logic cs_active; // low‑active chip‑select asserted

    assign sclk_rising =  sclk_sync[0] && !sclk_sync[1];
    assign cs_active   = !cs_n_sync[0];

    // --------------------------------------------------------------------
    // State machine definitions
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'd0,
        S_ACTIVE = 2'd1
    } state_t;

    // --------------------------------------------------------------------
    // Registers
    // --------------------------------------------------------------------
    state_t          state,     next_state;
    logic [2:0]      bit_cnt,   next_bit_cnt;
    logic [7:0]      shift_reg, next_shift;
    logic [7:0]      data_reg,  data_next;
    logic            valid_reg, valid_next;

    // --------------------------------------------------------------------
    // Combinational next‑state / next‑value logic
    // --------------------------------------------------------------------
    always_comb begin
        // Default (hold) values
        next_state   = state;
        next_bit_cnt = bit_cnt;
        next_shift   = shift_reg;
        data_next    = data_reg;
        valid_next   = 1'b0;

        case (state)
            S_IDLE: begin
                if (cs_active) begin
                    next_state   = S_ACTIVE;
                    next_bit_cnt = 3'd0;
                    next_shift   = 8'd0;
                end
            end

            S_ACTIVE: begin
                if (!cs_active) begin               // CS de‑asserted
                    next_state   = S_IDLE;
                    next_bit_cnt = 3'd0;
                    next_shift   = 8'd0;
                end else if (sclk_rising) begin     // capture a bit
                    // Form the shifted value including the newly sampled bit
                    logical [7:0] new_shift = {shift_reg[6:0], mosi_sync};

                    if (bit_cnt == 3'd7) begin      // 8th bit received
                        data_next    = new_shift;   // complete byte
                        valid_next   = 1'b1;        // pulse for one cycle
                        next_bit_cnt = 3'd0;        // ready for next byte
                        next_shift   = 8'd0;        // clear shift register
                    end else begin
                        next_shift   = new_shift;   // store partial byte
                        next_bit_cnt = bit_cnt + 3'd1;
                    end
                end
            end
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic (state registers, data, valid)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            state      <= next_state;
            bit_cnt    <= next_bit_cnt;
            shift_reg  <= next_shift;
            data_reg   <= data_next;
            valid_reg  <= valid_next;
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
