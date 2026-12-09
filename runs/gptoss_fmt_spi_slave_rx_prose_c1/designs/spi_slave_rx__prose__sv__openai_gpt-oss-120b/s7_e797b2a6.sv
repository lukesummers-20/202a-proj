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
    //  Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0, mosi_sync_1;
    logic cs_n_sync_0, cs_n_sync_1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_0 <= 1'b0;
            sclk_sync_1 <= 1'b0;
            mosi_sync_0 <= 1'b0;
            mosi_sync_1 <= 1'b0;
            cs_n_sync_0 <= 1'b1; // cs_n idle high
            cs_n_sync_1 <= 1'b1;
        end else begin
            sclk_sync_0 <= sclk;
            sclk_sync_1 <= sclk_sync_0;

            mosi_sync_0 <= mosi;
            mosi_sync_1 <= mosi_sync_0;

            cs_n_sync_0 <= cs_n;
            cs_n_sync_1 <= cs_n_sync_0;
        end
    end

    // --------------------------------------------------------------------
    //  Edge detection and state definition
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_1 && !sclk_sync_0; // one‑clk‑wide pulse in clk domain

    typedef enum logic [1:0] {
        S_IDLE    = 2'b00,
        S_RECEIVE = 2'b01
    } state_t;

    state_t state, nxt_state;

    // State transition
    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= nxt_state;
    end

    always_comb begin
        nxt_state = state;
        case (state)
            S_IDLE:    if (!cs_n_sync_1) nxt_state = S_RECEIVE;
            S_RECEIVE: if (cs_n_sync_1)  nxt_state = S_IDLE;
            default:   nxt_state = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    //  Bit counter, shift register, and output generation
    // --------------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;        // assembling received byte
    logic [7:0] new_shift;        // combinational next value of shift_reg

    // New shift value (MSB first)
    assign new_shift = {shift_reg[6:0], mosi_sync_1};

    // Default assignments for sequential block
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data      <= 8'b0;
            valid     <= 1'b0;
            shift_reg <= 8'b0;
            bit_cnt   <= 3'd0;
        end else begin
            // default de‑assert valid
            valid <= 1'b0;

            // Idle state clears counter (bit_cnt) and shift register
            if (state == S_IDLE) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'b0;
            end else begin // S_RECEIVE
                if (sclk_rising) begin
                    shift_reg <= new_shift;
                    bit_cnt   <= bit_cnt + 1'b1;

                    // When the 8th bit (bit_cnt == 7) is captured, output byte
                    if (bit_cnt == 3'd7) begin
                        data  <= new_shift;
                        valid <= 1'b1;
                    end
                end
            end
        end
    end

endmodule
