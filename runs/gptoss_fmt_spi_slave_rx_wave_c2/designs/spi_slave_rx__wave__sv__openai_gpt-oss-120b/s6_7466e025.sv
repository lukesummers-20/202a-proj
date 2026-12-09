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
    // Synchronizers for the asynchronous SPI signals
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk or negedge rst_n) begin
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

    // Edge / level detection after synchronization
    logic sclk_rising;
    logic cs_active;
    logic mosi_sample;

    assign sclk_rising =  sclk_sync[0] & ~sclk_sync[1]; // rising edge of SCLK
    assign cs_active   = ~cs_n_sync[0];               // cs_n is low => active
    assign mosi_sample =  mosi_sync[0];               // stable MOSI value

    // --------------------------------------------------------------------
    // State machine to control reception
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE = 2'b00,
        RX   = 2'b01
    } state_t;

    state_t state, state_next;
    logic [2:0] bit_cnt;      // counts 0‑7 for each byte
    logic [7:0] shift_reg;   // assembling the received byte

    // State register
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= state_next;
    end

    // Next‑state combinational logic
    always_comb begin
        state_next = state;
        case (state)
            IDLE: if (cs_active)                 state_next = RX;
            RX:   if (!cs_active)                state_next = IDLE;
            default:                              state_next = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Reception logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bit_cnt   <= 3'd0;
            shift_reg <= 8'd0;
            data      <= 8'd0;
            valid     <= 1'b0;
        end else begin
            // Default: valid low unless asserted below
            valid <= 1'b0;

            case (state)
                IDLE: begin
                    // Ensure clean start when idle
                    bit_cnt   <= 3'd0;
                    shift_reg <= 8'd0;
                end

                RX: begin
                    if (sclk_rising) begin
                        // Shift in the new bit (MSB first)
                        shift_reg <= {mosi_sample, shift_reg[7:1]};

                        if (bit_cnt == 3'd7) begin
                            // Byte complete
                            data  <= {mosi_sample, shift_reg[7:1]}; // Same as shifted value
                            valid <= 1'b1;                          // One‑cycle pulse
                            bit_cnt <= 3'd0;                       // Start next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
            endcase
        end
    end

endmodule
