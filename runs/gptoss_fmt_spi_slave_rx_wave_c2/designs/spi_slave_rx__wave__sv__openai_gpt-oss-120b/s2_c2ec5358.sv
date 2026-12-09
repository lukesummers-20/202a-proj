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
    // Synchronizers for asynchronous inputs (2‑stage flip‑flops)
    // --------------------------------------------------------------------
    logic sclk_sync_d, sclk_sync_q;
    logic cs_n_sync_d, cs_n_sync_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync_d <= 1'b0;
            sclk_sync_q <= 1'b0;
            cs_n_sync_d <= 1'b1;
            cs_n_sync_q <= 1'b1;
        end else begin
            sclk_sync_d <= sclk;
            sclk_sync_q <= sclk_sync_d;
            cs_n_sync_d <= cs_n;
            cs_n_sync_q <= cs_n_sync_d;
        end
    end

    // --------------------------------------------------------------------
    // Edge detection (sclk rising) and active‑low CS detection
    // --------------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = sclk_sync_d && !sclk_sync_q;   // rising edge in clk domain

    logic cs_active; // low = selected
    assign cs_active = !cs_n_sync_d;

    // --------------------------------------------------------------------
    // Simple state machine: IDLE when CS is high, RECEIVE when CS low
    // --------------------------------------------------------------------
    typedef enum logic [0:0] {S_IDLE, S_RECV} state_t;
    state_t state, state_next;

    always_comb begin
        state_next = cs_active ? S_RECV : S_IDLE;
    end

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= state_next;
    end

    // --------------------------------------------------------------------
    // Receive logic
    // --------------------------------------------------------------------
    logic [2:0]   bit_cnt;   // counts 0‑7
    logic [7:0]   shift_reg;

    // default output values
    logic         valid_reg;
    logic [7:0]   data_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            // default pulse low
            valid_reg <= 1'b0;

            if (state == S_RECV) begin
                if (sclk_rising) begin
                    // shift in MOSI (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi};

                    if (bit_cnt == 3'd7) begin
                        // last bit received: capture byte and assert valid
                        data_reg  <= {shift_reg[6:0], mosi};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;   // prepare for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // CS not active: reset bit counter
                bit_cnt <= 3'd0;
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
