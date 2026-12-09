module spi_slave_rx (
    input  logic       clk,    // system clock
    input  logic       rst_n,  // active-low synchronous reset
    input  logic       sclk,   // SPI clock from master (asynchronous to clk)
    input  logic       mosi,   // master-out slave-in data
    input  logic       cs_n,   // active-low chip select
    output logic [7:0] data,   // last complete byte received
    output logic       valid   // one-clk-cycle pulse when data is updated
);

    // ----------- Synchronizers for asynchronous inputs -----------
    logic [1:0] sclk_sync;
    logic [1:0] mosi_sync;
    logic [1:0] cs_n_sync;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sclk_sync <= '{default:0};
            mosi_sync <= '{default:0};
            cs_n_sync <= '{default:1}; // cs_n idle high
        end else begin
            sclk_sync[0] <= sclk;
            sclk_sync[1] <= sclk_sync[0];

            mosi_sync[0] <= mosi;
            mosi_sync[1] <= mosi_sync[0];

            cs_n_sync[0] <= cs_n;
            cs_n_sync[1] <= cs_n_sync[0];
        end
    end

    // ----------- Edge detection ----------
    logic sclk_rising;
    assign sclk_rising =  sclk_sync[1] && !sclk_sync[0]; // rising edge in clk domain

    // ----------- State machine (idle / active) ----------
    typedef enum logic [1:0] {
        S_IDLE  = 2'b00,
        S_ACTIVE = 2'b01
    } state_t;

    state_t state, next_state;

    always_ff @(posedge clk) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    always_comb begin
        next_state = state;
        case (state)
            S_IDLE:  if (!cs_n_sync[1]) next_state = S_ACTIVE;
            S_ACTIVE: if (cs_n_sync[1])  next_state = S_IDLE;
            default: next_state = S_IDLE;
        endcase
    end

    // ----------- Bit counter ----------
    logic [2:0] bit_cnt;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt <= 3'd0;
        end else if (cs_n_sync[1]) begin               // idle -> clear
            bit_cnt <= 3'd0;
        end else if (sclk_rising) begin
            if (bit_cnt == 3'd7)
                bit_cnt <= 3'd0;                       // start next byte
            else
                bit_cnt <= bit_cnt + 1;
        end
    end

    // ----------- Shift register ----------
    logic [7:0] shift_reg;
    logic [7:0] shift_next;

    assign shift_next = {shift_reg[6:0], mosi_sync[1]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 8'd0;
        end else if (cs_n_sync[1]) begin
            shift_reg <= 8'd0;
        end else if (sclk_rising) begin
            shift_reg <= shift_next;
        end
    end

    // ----------- Valid pulse and data register ----------
    logic valid_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            valid_reg <= 1'b0;
            data      <= 8'd0;
        end else if (cs_n_sync[1]) begin
            valid_reg <= 1'b0;
        end else if (sclk_rising && bit_cnt == 3'd7) begin
            data      <= shift_next;   // byte just completed
            valid_reg <= 1'b1;         // one‑clk‑cycle pulse
        end else begin
            valid_reg <= 1'b0;
        end
    end

    assign valid = valid_reg;

endmodule
