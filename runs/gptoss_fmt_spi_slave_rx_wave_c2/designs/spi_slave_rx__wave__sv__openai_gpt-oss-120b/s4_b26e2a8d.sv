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
    // Synchronize asynchronous inputs to clk domain
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
        end
    end

    // ------------------------------------------------------------
    // Edge detection (rising edge of sclk) and chip‑select status
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising = (sclk_sync[1] == 1'b0) && (sclk_sync[0] == 1'b1); // 0→1 transition

    logic cs_active; // asserted when cs_n is low
    assign cs_active = !cs_n_sync[1]; // synchronized, stable value

    // ------------------------------------------------------------
    // State machine: IDLE -> RECEIVE while cs_n low
    // ------------------------------------------------------------
    typedef enum logic [0:0] {
        S_IDLE    = 1'b0,
        S_RECEIVE = 1'b1
    } state_t;

    state_t state, next_state;

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:    if (cs_active)          next_state = S_RECEIVE;
            S_RECEIVE: if (!cs_active)          next_state = S_IDLE;
        endcase
    end

    // ------------------------------------------------------------
    // Receive shift register, bit counter, and output register
    // ------------------------------------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt; // counts 0..7
    logic [7:0] data_reg;
    logic       valid_reg;

    // Sequential logic
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            shift_reg  <= 8'd0;
            bit_cnt    <= 3'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            state <= next_state;
            // default: no valid pulse
            valid_reg <= 1'b0;

            if (state == S_RECEIVE) begin
                if (sclk_rising) begin
                    // shift in new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi};

                    if (bit_cnt == 3'd7) begin
                        // complete byte received
                        data_reg  <= {shift_reg[6:0], mosi}; // byte formed after this shift
                        valid_reg <= 1'b1;                 // one‑cycle pulse
                        bit_cnt   <= 3'd0;                 // ready for next byte
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // IDLE state: clear bit counter and shift register
                bit_cnt   <= 3'd0;
                shift_reg <= 8'd0;
            end
        end
    end

    // ------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
