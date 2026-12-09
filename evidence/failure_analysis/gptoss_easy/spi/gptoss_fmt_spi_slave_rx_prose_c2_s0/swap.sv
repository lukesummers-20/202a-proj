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
    // Synchronizers for asynchronous inputs (double‑flop)
    // ------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic [1:0] mosi_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= 2'b0;
            cs_n_sync <= 2'b11;   // idle high
            mosi_sync <= 2'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= {mosi_sync[0], mosi};
        end
    end

    // ------------------------------------------------------------
    // Edge detection (rising edge of sclk) and active‑low cs
    // ------------------------------------------------------------
    logic sclk_rising;
    assign sclk_rising =  !sclk_sync[0] && sclk_sync[1];

    logic cs_n_active;
    assign cs_n_active = !cs_n_sync[0];   // low = active

    // ------------------------------------------------------------
    // State machine definition
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'b00,
        S_ACTIVE = 2'b01
    } state_t;

    state_t   state;
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] shift_reg;   // shift register for incoming bits

    // ------------------------------------------------------------
    // Combinational next shift value
    // ------------------------------------------------------------
    logic [7:0] shift_next;
    always_comb begin
        shift_next = shift_reg;
        if (state == S_ACTIVE && cs_n_active && sclk_rising) begin
            // MSB first: new bit enters at bit[7], shift right
            shift_next = {mosi_sync[0], shift_reg[7:1]};
        end
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data       <= 8'd0;
            valid      <= 1'b0;
        end else begin
            // default de‑assert valid each cycle
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (cs_n_active) begin
                        state     <= S_ACTIVE;
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end
                end

                S_ACTIVE: begin
                    if (!cs_n_active) begin               // cs_n returned high
                        state     <= S_IDLE;
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end else if (sclk_rising) begin
                        // shift in new bit
                        shift_reg <= shift_next;

                        if (bit_cnt == 3'd7) begin        // eighth bit captured
                            data  <= shift_next;          // complete byte
                            valid <= 1'b1;                 // pulse for one clk
                            bit_cnt <= 3'd0;              // prepare for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 1;
                        end
                    end
                end
            endcase
        end
    end

endmodule
