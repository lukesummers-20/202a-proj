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
    // Synchronizers for the asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    // --------------------------------------------------------------------
    // Edge detection
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[0] & ~sclk_sync[1]; // rising edge after sync

    // --------------------------------------------------------------------
    // State machine
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE   = 2'b00,
        ACTIVE = 2'b01
    } state_t;

    state_t           state;
    logic [2:0]       bit_cnt;   // 0‑7
    logic [7:0]       shift_reg;
    logic [7:0]       data_reg;
    logic             valid_reg;

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // reset synchronizers
            sclk_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // cs_n inactive (high) after reset
            mosi_sync <= 2'b00;

            // reset FSM and data path
            state      <= IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // ------------------------------------------------------------
            // 1) Synchronize asynchronous inputs (two‑stage)
            // ------------------------------------------------------------
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            // ------------------------------------------------------------
            // 2) Default outputs
            // ------------------------------------------------------------
            valid_reg <= 1'b0;          // pulse default low

            // ------------------------------------------------------------
            // 3) FSM handling
            // ------------------------------------------------------------
            case (state)
                IDLE: begin
                    // wait for cs_n to become active (low)
                    if (!cs_n_sync[0]) begin
                        state     <= ACTIVE;
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end
                end

                ACTIVE: begin
                    // if chip select is released, return to idle
                    if (cs_n_sync[0]) begin
                        state <= IDLE;
                    end
                    else if (sclk_rising) begin
                        // compute the next shift register value
                        logic [7:0] next_shift;
                        next_shift = {shift_reg[6:0], mosi_sync[0]};

                        // store shifted value
                        shift_reg <= next_shift;

                        if (bit_cnt == 3'd7) begin
                            // a complete byte has been received
                            data_reg  <= next_shift;
                            valid_reg <= 1'b1;      // one‑cycle pulse
                            // prepare for next byte (still in ACTIVE)
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'd0;
                        end
                        else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
