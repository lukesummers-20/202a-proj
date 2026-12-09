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
    // 1. Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // idle (cs_n high)
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection (in clk domain)
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = ( !sclk_sync[0] && sclk_sync[1] );

    // ------------------------------------------------------------
    // 3. State machine
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE    = 1'b0,
        S_RECEIVE = 1'b1
    } state_t;

    state_t           state_d, state_q;
    logic [2:0]       cnt_d,   cnt_q;        // bit counter (0‑7)
    logic [7:0]       shift_d, shift_q;     // shift register
    logic             valid_d, valid_q;

    // Sequential register update
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q   <= S_IDLE;
            cnt_q     <= 3'd0;
            shift_q   <= 8'd0;
            data      <= 8'd0;
            valid_q   <= 1'b0;
        end else begin
            state_q <= state_d;
            cnt_q   <= cnt_d;
            shift_q <= shift_d;
            valid_q <= valid_d;

            // capture completed byte
            if (valid_d) data <= shift_d;
            valid     <= valid_q;   // one‑cycle pulse to output port
        end
    end

    // Combinational next‑state / next‑value logic
    always_comb begin
        // defaults
        state_d = state_q;
        cnt_d   = cnt_q;
        shift_d = shift_q;
        valid_d = 1'b0;

        case (state_q)
            S_IDLE: begin
                if (!cs_n_sync[0]) begin               // cs_n asserted (active low)
                    state_d = S_RECEIVE;
                    cnt_d   = 3'd0;
                    shift_d = 8'd0;
                end
            end
            S_RECEIVE: begin
                if (cs_n_sync[0]) begin                 // cs_n de‑asserted → back to idle
                    state_d = S_IDLE;
                    cnt_d   = 3'd0;
                end else if (sclk_rising) begin        // capture on SPI clock rising edge
                    // shift left, capture new bit at LSB (MSB first transmission)
                    shift_d = {shift_q[6:0], mosi_sync[0]};
                    if (cnt_q == 3'd7) begin           // 8th bit received
                        valid_d = 1'b1;                // pulse valid
                        cnt_d   = 3'd0;                // ready for next byte
                        shift_d = 8'd0;                // clear shift register for next byte
                    end else begin
                        cnt_d = cnt_q + 3'd1;
                    end
                end
            end
        endcase
    end

    // Output pulse (registered)
    always_ff @(posedge clk) begin
        if (!rst_n)
            valid <= 1'b0;
        else
            valid <= valid_q;
    end

endmodule
