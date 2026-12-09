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
    // 1.  Synchronize the asynchronous inputs to clk
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b11;   // cs_n idle high
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // Edge detection (mode 0: sample on rising edge)
    wire sclk_rising =  sclk_sync[1] && !sclk_sync[0];
    // cs_n is active‑low
    wire cs_n_active = !cs_n_sync[1];

    // ------------------------------------------------------------
    // 2.  State machine (IDLE = cs_n high, ACTIVE = cs_n low)
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE   = 1'b0,
        S_ACTIVE = 1'b1
    } state_t;

    state_t state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:   if (cs_n_active)            next_state = S_ACTIVE;
            S_ACTIVE: if (!cs_n_active)          next_state = S_IDLE;
            default:                               next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // 3.  Reception logic
    // ------------------------------------------------------------
    logic [7:0] shift_reg;       // shift register building the byte
    logic [2:0] bit_cnt;         // counts 0‑7 bits inside a byte

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset
            state     <= S_IDLE;
            shift_reg <= 8'd0;
            bit_cnt   <= 3'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            state <= next_state;
            valid <= 1'b0;                     // default: pulse low

            if (state == S_ACTIVE) begin
                // While chip‑select is asserted, watch for sclk edges
                if (sclk_rising) begin
                    // Shift in the new MOSI bit (MSB first)
                    logic [7:0] shifted;
                    shifted = {mosi_sync[1], shift_reg[7:1]};

                    if (bit_cnt == 3'd7) begin
                        // Whole byte received
                        data      <= shifted;   // update output data
                        valid     <= 1'b1;       // one‑cycle pulse
                        shift_reg <= shifted;   // keep for possible next byte
                        bit_cnt   <= 3'd0;      // start counting next byte
                    end else begin
                        shift_reg <= shifted;
                        bit_cnt   <= bit_cnt + 1;
                    end
                end
            end else begin
                // IDLE: cs_n high → discard any partial byte
                shift_reg <= 8'd0;
                bit_cnt   <= 3'd0;
            end
        end
    end
endmodule
