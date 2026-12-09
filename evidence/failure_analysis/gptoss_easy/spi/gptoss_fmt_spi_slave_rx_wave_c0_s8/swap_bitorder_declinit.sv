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
    //  Synchronizers for asynchronous inputs
    // --------------------------------------------------------------------
    logic [1:0] sclk_sync;
    logic [1:0] cs_n_sync;
    logic       mosi_sync;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_sync <= 2'b00;
            cs_n_sync <= 2'b11;   // cs_n idle high
            mosi_sync <= 1'b0;
        end else begin
            sclk_sync <= {sclk_sync[0], sclk};
            cs_n_sync <= {cs_n_sync[0], cs_n};
            mosi_sync <= mosi;
        end
    end

    // Edge detection and active‑low chip‑select detection
    logic sclk_rising; assign sclk_rising = !sclk_sync[1] && sclk_sync[0];
    logic cs_active; assign cs_active = !cs_n_sync[1];   // 1 = CS asserted (low)

    // --------------------------------------------------------------------
    //  State machine
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_RX   = 2'b01
    } state_t;

    state_t          state, state_next;
    logic [2:0]     bit_cnt;          // counts 0‑7
    logic [7:0]     shift_reg;        // shifting in bits
    logic [7:0]     data_reg;         // captured byte
    logic           valid_reg;       // pulse one clock cycle

    // ---------------------------------------------------------------
    //  Sequential logic
    // ---------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            bit_cnt    <= 3'd0;
            shift_reg  <= 8'd0;
            data_reg   <= 8'd0;
            valid_reg  <= 1'b0;
        end else begin
            state      <= state_next;
            valid_reg  <= 1'b0;          // default: no pulse

            case (state)
                S_IDLE: begin
                    if (cs_active) begin
                        // CS asserted – start receiving
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end
                end

                S_RX: begin
                    if (!cs_active) begin
                        // CS de‑asserted mid‑byte – abort
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'd0;
                    end else if (sclk_rising) begin
                        // Shift in MOSI on SCLK rising edge
                        shift_reg <= {shift_reg[6:0], mosi_sync};

                        if (bit_cnt == 3'd7) begin
                            // Complete byte received
                            data_reg  <= {shift_reg[6:0], mosi_sync};
                            valid_reg <= 1'b1;
                            bit_cnt   <= 3'd0;   // prepare for next byte
                        end else begin
                            bit_cnt <= bit_cnt + 3'd1;
                        end
                    end
                end
            endcase
        end
    end

    // ---------------------------------------------------------------
    //  Combinational next‑state logic
    // ---------------------------------------------------------------
    always_comb begin
        state_next = state;
        case (state)
            S_IDLE: if (cs_active) state_next = S_RX;
            S_RX:   if (!cs_active) state_next = S_IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    //  Output assignments
    // --------------------------------------------------------------------
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
