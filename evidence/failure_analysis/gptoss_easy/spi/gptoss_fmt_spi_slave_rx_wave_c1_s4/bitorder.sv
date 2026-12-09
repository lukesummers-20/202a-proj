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
    // Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sync_sclk;
    logic [1:0] sync_cs_n;
    logic [1:0] sync_mosi;

    // Edge detection
    logic sclk_rising;

    // Chip‑select active (low)
    logic cs_active;

    // --------------------------------------------------------------------
    // State machine definition
    // --------------------------------------------------------------------
    typedef enum logic [0:0] {
        IDLE,
        ACTIVE
    } state_e;

    state_e      state;
    logic [2:0]  bit_cnt;          // counts 0‑7
    logic [7:0] shift_reg;       // shift register for incoming byte

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset
            sync_sclk   <= 2'b00;
            sync_cs_n   <= 2'b11; // cs_n high (inactive)
            sync_mosi   <= 2'b00;

            state       <= IDLE;
            bit_cnt     <= 3'd0;
            shift_reg   <= 8'd0;

            data        <= 8'd0;
            valid       <= 1'b0;
        end else begin
            // ----------------------------------------------------------------
            // 1. Synchronize external signals
            // ----------------------------------------------------------------
            sync_sclk[0] <= sclk;
            sync_sclk[1] <= sync_sclk[0];

            sync_cs_n[0] <= cs_n;
            sync_cs_n[1] <= sync_cs_n[0];

            sync_mosi[0] <= mosi;
            sync_mosi[1] <= sync_mosi[0];

            // ----------------------------------------------------------------
            // 2. Derive useful conditions
            // ----------------------------------------------------------------
            sclk_rising <= (!sync_sclk[1]) && sync_sclk[0];
            cs_active   <= ~sync_cs_n[1];   // low = active

            // default pulse de‑asserted
            valid <= 1'b0;

            // ----------------------------------------------------------------
            // 3. State machine
            // ----------------------------------------------------------------
            case (state)
                IDLE: begin
                    if (cs_active) begin
                        state   <= ACTIVE;
                        bit_cnt <= 3'd0;
                        shift_reg <= 8'd0;
                    end
                end
                ACTIVE: begin
                    if (!cs_active) begin
                        // Chip‑select released – discard partial byte
                        state   <= IDLE;
                        bit_cnt <= 3'd0;
                        shift_reg <= 8'd0;
                    end else if (sclk_rising) begin
                        // Shift in the sampled MOSI bit (MSB first)
                        logic [7:0] next_shift;
                        next_shift = {shift_reg[6:0], sync_mosi[1]};

                        // Update shift register
                        shift_reg <= next_shift;

                        if (bit_cnt == 3'd7) begin
                            // Byte complete
                            data  <= next_shift;
                            valid <= 1'b1;
                            // Prepare for next byte
                            bit_cnt   <= 3'd0;
                            shift_reg <= 8'd0;
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule
