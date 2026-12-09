module sync_fifo (
    input  logic       clk,      // clock
    input  logic       rst_n,    // active-low synchronous reset
    input  logic       wr_en,    // write request
    input  logic [7:0] wr_data,  // data to write
    input  logic       rd_en,    // read request
    output logic [7:0] rd_data,  // data of the most recent accepted read (registered)
    output logic       full,     // 1 when 4 items are stored
    output logic       empty     // 1 when 0 items are stored
);
    // ------------------------------------------------------------------
    // Parameterisation
    // ------------------------------------------------------------------
    localparam int DEPTH   = 4;
    localparam int PTR_W   = $clog2(DEPTH);                 // 2 bits
    localparam int CNT_W   = $clog2(DEPTH + 1);             // 3 bits (0..4)

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // ------------------------------------------------------------------
    // State definition (pointers + count)
    // ------------------------------------------------------------------
    typedef struct packed {
        logic [PTR_W-1:0] wr_ptr;
        logic [PTR_W-1:0] rd_ptr;
        logic [CNT_W-1:0] cnt;
    } fifo_state_t;

    fifo_state_t state, next_state; logic write_enable, read_enable;

    // ------------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------------
    always_comb begin
        // default: hold current state
        next_state = state;

        // enable conditions based on current count
        write_enable = wr_en && (state.cnt != DEPTH);
        read_enable  = rd_en && (state.cnt != '0);

        // pointer updates
        if (write_enable) begin
            next_state.wr_ptr = state.wr_ptr + 1'b1;
        end
        if (read_enable) begin
            next_state.rd_ptr = state.rd_ptr + 1'b1;
        end

        // count update (write increments, read decrements)
        next_state.cnt = state.cnt + write_enable - read_enable;
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state.wr_ptr <= '0;
            state.rd_ptr <= '0;
            state.cnt    <= '0;
            rd_data      <= 8'b0;
        end else begin
            // write data if write is accepted
            if (wr_en && (state.cnt != DEPTH)) begin
                mem[state.wr_ptr] <= wr_data;
            end

            // read data if read is accepted
            if (rd_en && (state.cnt != '0)) begin
                rd_data <= mem[state.rd_ptr];
            end

            // commit next state
            state <= next_state;
        end
    end

    // ------------------------------------------------------------------
    // Output status flags
    // ------------------------------------------------------------------
    assign full  = (state.cnt == DEPTH);
    assign empty = (state.cnt == '0);

endmodule
