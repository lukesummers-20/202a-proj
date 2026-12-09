module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);
    // ------------------------------
    // Synchronizers for async signals
    // ------------------------------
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

    // Edge detection and decoded signals
    wire sclk_rising =  sclk_sync0 && !sclk_sync1;   // one‑cycle pulse in clk domain
    wire cs_active   = ~cs_n_sync1;                  // active‑low CS, synchronized
    wire mosi_sync    =  mosi_sync1;                 // synchronized data line

    // ------------------------------
    // State machine (idle / receive)
    // ------------------------------
    typedef enum logic [1:0] {
        S_IDLE    = 2'b00,
        S_RECEIVE = 2'b01
    } spi_state_t;

    spi_state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:    if (cs_active)           next_state = S_RECEIVE;
            S_RECEIVE: if (!cs_active)           next_state = S_IDLE;
            default:   next_state = S_IDLE;
        endcase
    end

    // ------------------------------
    // Receiver logic
    // ------------------------------
    logic [7:0] shift_reg;
    logic [2:0] bit_cnt;      // counts 0‑7
    logic [7:0] data_reg;
    logic       valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'b0;
            bit_cnt   <= 3'd0;
            data_reg  <= 8'b0;
            valid_reg <= 1'b0;
        end else begin
            // default de‑assert valid each cycle
            valid_reg <= 1'b0;

            if (cs_active) begin
                if (sclk_rising) begin
                    // shift in the new bit (MSB first)
                    shift_reg <= {shift_reg[6:0], mosi_sync};

                    if (bit_cnt == 3'd7) begin
                        // last bit received – capture byte and pulse valid
                        data_reg  <= {shift_reg[6:0], mosi_sync};
                        valid_reg <= 1'b1;
                        bit_cnt   <= 3'd0;
                        shift_reg <= 8'b0;
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end
            end else begin
                // CS high – clear partial byte
                bit_cnt   <= 3'd0;
                shift_reg <= 8'b0;
            end
        end
    end

    // Output assignments
    assign data  = data_reg;
    assign valid = valid_reg;

endmodule
