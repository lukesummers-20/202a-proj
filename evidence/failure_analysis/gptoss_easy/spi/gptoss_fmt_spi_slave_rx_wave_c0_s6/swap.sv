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
    // Synchronizers for asynchronous inputs
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b11;   // cs_n inactive (high)
            mosi_sync <= 2'b0;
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
    logic cs_n_active; // asserted when low

    assign sclk_rising  =  !sclk_sync[1] && sclk_sync[0];
    assign cs_n_active  = ~cs_n_sync[1];   // active‑low after sync

    // ------------------------------------------------------------
    // State machine definition
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE,
        S_CAPTURE
    } state_t;

    state_t            state, next_state;
    logic [7:0]       shift_reg;
    logic [2:0]       bit_cnt;       // counts 0‑7
    logic             valid_int;

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // default: no pulse unless generated below
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (cs_n_active) begin          // CS asserted low -> start capture
                        state     <= S_CAPTURE;
                        shift_reg <= 8'd0;
                        bit_cnt   <= 3'd0;
                    end
                end

                S_CAPTURE: begin
                    if (!cs_n_active) begin        // CS de‑asserted -> drop to idle, discard partial byte
                        state     <= S_IDLE;
                        shift_reg <= 8'd0;
                        bit_cnt   <= 3'd0;
                    end else if (sclk_rising) begin // Sample on rising edge of SCLK
                        // Shift in new bit (MSB first)
                        shift_reg <= {shift_reg[6:0], mosi_sync[1]};

                        if (bit_cnt == 3'd7) begin   // 8th bit received
                            data   <= {shift_reg[6:0], mosi_sync[1]}; // captured byte
                            valid  <= 1'b1;            // pulse valid for one clk
                            // Prepare for next byte
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'd0;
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
