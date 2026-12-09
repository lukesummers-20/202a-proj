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
    // 1. Synchronize asynchronous inputs into the clk domain
    // ------------------------------------------------------------
    logic sclk_sync0, sclk_sync1;
    logic mosi_sync0, mosi_sync1;
    logic cs_n_sync0, cs_n_sync1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync0 <= 1'b0;
            sclk_sync1 <= 1'b0;
            mosi_sync0 <= 1'b0;
            mosi_sync1 <= 1'b0;
            cs_n_sync0 <= 1'b1;
            cs_n_sync1 <= 1'b1;
        end else begin
            sclk_sync0 <= sclk;
            sclk_sync1 <= sclk_sync0;

            mosi_sync0 <= mosi;
            mosi_sync1 <= mosi_sync0;

            cs_n_sync0 <= cs_n;
            cs_n_sync1 <= cs_n_sync0;
        end
    end

    // ------------------------------------------------------------
    // 2. Edge detection for sclk (rising edge) in clk domain
    // ------------------------------------------------------------
    logic sclk_sync1_d;
    logic sclk_rising;

    always_ff @(posedge clk) begin
        if (!rst_n)
            sclk_sync1_d <= 1'b0;
        else
            sclk_sync1_d <= sclk_sync1;
    end

    assign sclk_rising = sclk_sync1 & ~sclk_sync1_d;

    // ------------------------------------------------------------
    // 3. State machine definition
    // ------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE    = 2'b00,
        S_RECEIVE = 2'b01
    } state_t;

    state_t state, next_state;

    // ------------------------------------------------------------
    // 4. Receiver registers (grouped in a packed struct)
    // ------------------------------------------------------------
    typedef struct packed {
        logic [7:0] shift;
        logic [2:0] cnt;
    } recv_t;

    recv_t recv;

    // ------------------------------------------------------------
    // 5. Sequential logic: state register, receiver, outputs
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            recv.shift   <= 8'd0;
            recv.cnt     <= 3'd0;
            data         <= 8'd0;
            valid        <= 1'b0;
        end else begin
            // default de‑assert valid each cycle
            valid <= 1'b0;

            case (state)
                S_IDLE: begin
                    if (~cs_n_sync1) begin                // CS went low → start transaction
                        state      <= S_RECEIVE;
                        recv.shift <= 8'd0;
                        recv.cnt   <= 3'd0;
                    end
                end

                S_RECEIVE: begin
                    // If CS returns high, abort current byte
                    if (cs_n_sync1) begin
                        state      <= S_IDLE;
                        recv.shift <= 8'd0;
                        recv.cnt   <= 3'd0;
                    end
                    // Sample MOSI on each rising edge of SCLK while CS is active
                    else if (sclk_rising) begin
                        // Shift in the new bit (MSB first)
                        recv.shift <= {recv.shift[6:0], mosi_sync1};

                        if (recv.cnt == 3'd7) begin          // eighth bit received
                            data  <= {recv.shift[6:0], mosi_sync1}; // assembled byte
                            valid <= 1'b1;                   // one‑clk‑cycle pulse
                            recv.cnt   <= 3'd0;              // prepare for next byte
                            recv.shift <= 8'd0;
                        end else begin
                            recv.cnt <= recv.cnt + 1'b1;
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
