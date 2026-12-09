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
    // 2‑stage synchronizers for the asynchronous inputs
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // cs_n inactive (high) after reset
            mosi_sync <= 2'b00;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // ------------------------------------------------------------
    // Edge detection (after synchronization)
    // ------------------------------------------------------------
    logic sclk_rising;
    logic cs_active;   // high when chip is selected (cs_n low)

    assign sclk_rising =  sclk_sync[0] && !sclk_sync[1];
    assign cs_active   = ~cs_n_sync[0];

    // ------------------------------------------------------------
    // Receive state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE,
        S_RX
    } state_t;

    state_t          state;
    logic [2:0]     bit_cnt;   // counts 0‑7
    logic [7:0]     shift_reg; // shift register for incoming bits

    // default output values
    assign valid = 1'b0; // will be overridden inside sequential block when needed

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // default: de‑assert valid each cycle
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (cs_active) begin
                        state   <= S_RX;
                        bit_cnt <= 3'd0;
                    end
                end

                S_RX: begin
                    if (!cs_active) begin
                        // CS released – discard any partial byte
                        state    <= S_IDLE;
                        bit_cnt  <= 3'd0;
                        shift_reg<= 8'd0;
                    end else if (sclk_rising) begin
                        // Shift in the current MOSI sample
                        shift_reg <= {shift_reg[6:0], mosi_sync[0]};

                        if (bit_cnt == 3'd7) begin
                            // Byte complete
                            data   <= {shift_reg[6:0], mosi_sync[0]};
                            valid  <= 1'b1;
                            bit_cnt<= 3'd0;   // start next byte
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
