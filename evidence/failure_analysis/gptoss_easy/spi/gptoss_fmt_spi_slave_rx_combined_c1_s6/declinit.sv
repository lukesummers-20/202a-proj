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
    // 2‑stage synchronizers for the asynchronous SPI signals
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    // Synchronize on every system clock
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            mosi_sync <= 2'b0;
            cs_n_sync <= 2'b1;          // cs_n idle high after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // Synchronized (current) values
    logic sclk_curr; assign sclk_curr = sclk_sync[0];
    logic sclk_prev; assign sclk_prev = sclk_sync[1];
    logic mosi_curr; assign mosi_curr = mosi_sync[0];
    logic cs_n_curr; assign cs_n_curr = cs_n_sync[0];

    // Detect a rising edge of the synchronized SCLK
    logic sclk_rising;
    assign sclk_rising = sclk_curr && !sclk_prev;

    // ------------------------------------------------------------
    // State machine: IDLE when CS_N is high, RECEIVE otherwise
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE   = 1'b0,
        S_RECEIVE = 1'b1
    } state_t;

    state_t state, next_state;

    // ------------------------------------------------------------
    // Datapath: shift register, bit counter, output registers
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;          // counts 0‑7

    logic [7:0] data_reg;
    logic       valid_reg;

    assign data  = data_reg;
    assign valid = valid_reg;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous reset (synchronous to clk)
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // ----------------------------------------------------
            // State update based on CS_N
            // ----------------------------------------------------
            if (cs_n_curr)
                state <= S_IDLE;
            else
                state <= S_RECEIVE;

            // Default: valid low each cycle
            valid_reg <= 1'b0;

            case (state)
                S_IDLE: begin
                    // When idle, clear the bit counter
                    bit_cnt <= 3'd0;
                end

                S_RECEIVE: begin
                    if (sclk_rising) begin
                        if (bit_cnt < 3'd7) begin
                            // Shift in next bit
                            shift_reg <= {shift_reg[6:0], mosi_curr};
                            bit_cnt   <= bit_cnt + 1'b1;
                        end else begin
                            // Last (8th) bit received: capture byte
                            data_reg  <= {shift_reg[6:0], mosi_curr};
                            valid_reg <= 1'b1;          // one‑cycle pulse
                            bit_cnt   <= 3'd0;          // ready for next byte
                            shift_reg  <= 8'd0;         // optional clear
                        end
                    end
                end

                default: ; // never reached
            endcase
        end
    end
endmodule
