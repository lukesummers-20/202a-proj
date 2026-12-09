module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // ---------- Synchronizers ----------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11; // cs_n high (inactive) after reset
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            mosi_sync <= {mosi_sync[0], mosi};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // Edge detection (rising edge of sclk) and chip‑select status
    logic sclk_rising;
    logic cs_active; // high when cs_n is asserted (active low)

    assign sclk_rising =  ~sclk_sync[1] & sclk_sync[0];
    assign cs_active   = ~cs_n_sync[1];

    // ---------- State machine ----------
    typedef enum logic [0:0] {
        ST_IDLE,
        ST_RX
    } sm_state_t;

    sm_state_t cur_state, nxt_state;

    always_comb begin
        case (cur_state)
            ST_IDLE: nxt_state = cs_active ? ST_RX : ST_IDLE;
            ST_RX:   nxt_state = cs_active ? ST_RX : ST_IDLE;
            default: nxt_state = ST_IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            cur_state <= ST_IDLE;
        else
            cur_state <= nxt_state;
    end

    // ---------- Receiver logic ----------
    logic [2:0] bit_cnt;   // counts 0..7
    logic [7:0] shift_reg;

    // Default assignments
    logic data_next;
    logic valid_next;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: clear valid pulse each cycle
            valid <= 1'b0;

            if (cur_state == ST_RX) begin
                if (sclk_rising) begin
                    // Shift in MSB‑first data
                    shift_reg <= {shift_reg[6:0], mosi_sync[1]};
                    if (bit_cnt == 3'd7) begin
                        // Complete byte received
                        data  <= {shift_reg[6:0], mosi_sync[1]}; // final assembled byte
                        valid <= 1'b1;                           // one‑cycle pulse
                        bit_cnt <= 3'd0;                         // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // Idle state: reset counters
                bit_cnt   <= 3'd0;
                // shift_reg may retain last value; not required to clear
            end
        end
    end

endmodule
