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
    // 1. Synchronizers for asynchronous SPI signals
    // ------------------------------------------------------------
    logic sclk_sync_0, sclk_sync_1;
    logic mosi_sync_0 , mosi_sync_1 ;
    logic cs_n_sync_0 , cs_n_sync_1 ;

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

    // ------------------------------------------------------------
    // 2. Edge detection in the clk domain
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  ~sclk_sync_1 & sclk_sync_0; // one‑clk‑cycle pulse

    // ------------------------------------------------------------
    // 3. Simple FSM: IDLE / RECEIVE
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE,
        S_RECV
    } state_t;

    state_t cur_state, nxt_state;

    // State register
    always_ff @(posedge clk) begin
        if (!rst_n)
            cur_state <= S_IDLE;
        else
            cur_state <= nxt_state;
    end

    // Next‑state logic
    always_comb begin
        nxt_state = cur_state;
        unique case (cur_state)
            S_IDLE: if (!cs_n_sync_1) nxt_state = S_RECV; // cs_n asserted low
            S_RECV: if ( cs_n_sync_1) nxt_state = S_IDLE; // cs_n released
        endcase
    end

    // ------------------------------------------------------------
    // 4. Data reception
    // ------------------------------------------------------------
    logic [2:0] bit_cnt;          // counts 0‑7 within a byte
    logic [7:0] shift_reg;       // shift register for incoming bits

    // Output registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            data   <= 8'd0;
            valid  <= 1'b0;
            bit_cnt <= 3'd0;
            shift_reg <= 8'd0;
        end else begin
            // default de‑assert valid
            valid <= 1'b0;

            // If CS is high (idle), clear counters & shift register
            if (cs_n_sync_1) begin
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end else begin
                // Receiving mode: sample MOSI on SCLK rising edge
                if (sclk_rising) begin
                    // Shift right: new bit becomes MSB (MSB‑first transmission)
                    shift_reg <= {mosi_sync_1, shift_reg[7:1]};

                    if (bit_cnt == 3'd7) begin
                        // Completed a byte
                        data  <= {mosi_sync_1, shift_reg[7:1]}; // same as shift_reg after shift
                        valid <= 1'b1;                         // one‑cycle pulse
                        bit_cnt <= 3'd0;                       // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end
        end
    end

endmodule
