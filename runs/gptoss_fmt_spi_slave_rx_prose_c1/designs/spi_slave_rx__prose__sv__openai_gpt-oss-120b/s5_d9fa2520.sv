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
    // Synchronizers for asynchronous inputs (2‑stage)
    // --------------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    // Previous value of synchronized sclk to detect edges
    logic sclk_prev;

    // --------------------------------------------------------------------
    // Edge detection
    // --------------------------------------------------------------------
    logic sclk_rise;
    assign sclk_rise = sclk_sync1 & ~sclk_prev;   // rising edge in clk domain

    // --------------------------------------------------------------------
    // State machine
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_RX   = 2'b01
    } state_t;

    state_t    state, next_state;

    // --------------------------------------------------------------------
    // Reception registers
    // --------------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;      // counts 0‑7

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        // ----------- reset handling ------------
        if (!rst_n) begin
            // synchronizer pipeline reset
            sclk_sync0  <= 1'b0;
            sclk_sync1  <= 1'b0;
            mosi_sync0  <= 1'b0;
            mosi_sync1  <= 1'b0;
            cs_n_sync0  <= 1'b1;   // idle high
            cs_n_sync1  <= 1'b1;
            sclk_prev   <= 1'b0;

            // FSM and data registers
            state       <= S_IDLE;
            shift_reg   <= 8'd0;
            bit_cnt     <= 3'd0;
            data        <= 8'd0;
            valid       <= 1'b0;
        end else begin
            // --------- input synchronizers ----------
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;

            // --------- edge memory -----------------
            sclk_prev <= sclk_sync1;

            // --------- state transition ------------
            state <= next_state;

            // Default pulse
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    // Keep registers cleared while idle
                    shift_reg <= 8'd0;
                    bit_cnt   <= 3'd0;
                end
                S_RX: begin
                    if (cs_n_sync1) begin
                        // Chip‑select released – go idle, clear registers
                        shift_reg <= 8'd0;
                        bit_cnt   <= 3'd0;
                    end else if (sclk_rise) begin
                        // Shift in incoming bit (MSB first)
                        shift_reg <= {mosi_sync1, shift_reg[7:1]};

                        if (bit_cnt == 3'd7) begin
                            // Byte complete
                            data  <= {mosi_sync1, shift_reg[7:1]};
                            valid <= 1'b1;
                            // Prepare for next byte
                            shift_reg <= 8'd0;
                            bit_cnt   <= 3'd0;
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
                default: ; // should never occur
            endcase
        end
    end

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    // --------------------------------------------------------------------
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: if (!cs_n_sync1) next_state = S_RX;   // cs_n fell low
            S_RX:   if (cs_n_sync1)  next_state = S_IDLE; // cs_n went high
            default: next_state = S_IDLE;
        endcase
    end

endmodule
