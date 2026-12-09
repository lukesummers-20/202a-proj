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
    logic sclk_sync0, sclk_sync1, sclk_prev;
    logic cs_n_sync0, cs_n_sync1, cs_n_prev;
    logic mosi_sync0, mosi_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            sclk_prev   <= 1'b0;

            cs_n_sync0 <= 1'b1; // idle high
            cs_n_sync1 <= 1'b1;
            cs_n_prev   <= 1'b1;

            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
        end else begin
            // sclk synchronizer
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;
            sclk_prev   <= sclk_sync1;

            // cs_n synchronizer
            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
            cs_n_prev   <= cs_n_sync1;

            // mosi synchronizer
            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;
        end
    end

    // Edge detection (single‑clock‑cycle pulses in clk domain)
    logic sclk_rising;
    assign sclk_rising = sclk_sync1 && !sclk_prev;

    // Active‑low chip select after sync
    logic cs_active;
    assign cs_active = !cs_n_sync1;

    // ------------------------------------------------------------
    // Receiver state machine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_RECEIVE = 2'b01
    } state_t;

    state_t           state;
    logic [2:0]       bitcnt;       // counts 0‑7
    logic [7:0]       shift_reg;
    logic [7:0]       data_reg;
    logic             valid_reg;

    // default output assignments
    assign data  = data_reg;
    assign valid = valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bitcnt     <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // valid is a single‑cycle pulse
            valid_reg <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (cs_active) begin
                        state     <= S_RECEIVE;
                        bitcnt    <= 3'd0;
                        shift_reg <= 8'd0;
                    end
                end

                S_RECEIVE: begin
                    if (!cs_active) begin               // CS de‑asserted -> abort current byte
                        state     <= S_IDLE;
                        bitcnt    <= 3'd0;
                        shift_reg <= 8'd0;
                    end else if (sclk_rising) begin      // sample MOSI on rising edge
                        logic [7:0] new_shift;
                        new_shift = {shift_reg[6:0], mosi_sync1};

                        if (bitcnt == 3'd7) begin       // last bit of the byte
                            data_reg   <= new_shift;   // capture completed byte
                            valid_reg  <= 1'b1;          // pulse valid
                            shift_reg  <= 8'd0;          // prepare for next byte
                            bitcnt     <= 3'd0;
                        end else begin
                            shift_reg <= new_shift;
                            bitcnt    <= bitcnt + 3'd1;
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
