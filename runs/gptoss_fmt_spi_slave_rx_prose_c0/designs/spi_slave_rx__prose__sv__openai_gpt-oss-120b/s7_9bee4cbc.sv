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
    //  Synchronizers for asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_sync   <= 2'b0;
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_sync[0]   <= cs_n;
            cs_sync[1]   <= cs_sync[0];
        end
    end

    // --------------------------------------------------------------------
    //  Edge detection for synchronized sclk (rising edge)
    // --------------------------------------------------------------------
    logic sclk_prev, sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_prev <= 1'b0;
        else
            sclk_prev <= sclk_sync[1];
    end

    assign sclk_rising = sclk_sync[1] && !sclk_prev;

    // --------------------------------------------------------------------
    //  State machine (IDLE / ACTIVE)
    // --------------------------------------------------------------------
    typedef enum logic [0:0] {
        IDLE   = 1'b0,
        ACTIVE = 1'b1
    } state_t;

    logic cs_active;                    // asserted when cs_n is low
    assign cs_active = ~cs_sync[1];

    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        case (state)
            IDLE:   next_state = cs_active ? ACTIVE : IDLE;
            ACTIVE: next_state = cs_active ? ACTIVE : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    //  Bit counter, shift register and capture logic
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;
    logic [7:0] shift_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
        end else if (state == IDLE) begin
            bit_cnt <= 3'd0;
        end else if (sclk_rising) begin
            shift_reg <= {shift_reg[6:0], mosi_sync[1]};
            if (bit_cnt == 3'd7)
                bit_cnt <= 3'd0;          // prepare for next byte
            else
                bit_cnt <= bit_cnt + 1;
        end
    end

    // --------------------------------------------------------------------
    //  Byte‑ready pulse (one‑cycle) and output registers
    // --------------------------------------------------------------------
    logic byte_ready;
    always_ff @(posedge clk) begin
        if (!rst_n)
            byte_ready <= 1'b0;
        else if (state == ACTIVE && sclk_rising && bit_cnt == 3'd7)
            byte_ready <= 1'b1;          // 8th bit captured
        else
            byte_ready <= 1'b0;
    end

    // Output data register
    always_ff @(posedge clk) begin
        if (!rst_n)
            data <= 8'd0;
        else if (byte_ready)
            data <= shift_reg;
    end

    // Output valid pulse (one clk cycle)
    always_ff @(posedge clk) begin
        if (!rst_n)
            valid <= 1'b0;
        else
            valid <= byte_ready;
    end

endmodule
