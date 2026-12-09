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

    // --------------------------------------------------------------------
    // FIFO storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];               // 4‑deep, 8‑bit entries

    // --------------------------------------------------------------------
    // State record
    // --------------------------------------------------------------------
    typedef struct packed {
        logic [1:0] wr_ptr;   // write pointer (next location to store)
        logic [1:0] rd_ptr;   // read  pointer (oldest element)
        logic [2:0] cnt;      // number of stored items (0..4)
    } fifo_state_t;

    fifo_state_t state, next_state;

    // --------------------------------------------------------------------
    // Sequential logic (state update, memory write, data output)
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            state.wr_ptr <= 2'd0;
            state.rd_ptr <= 2'd0;
            state.cnt    <= 3'd0;

            rd_data      <= 8'd0;
            full         <= 1'b0;
            empty        <= 1'b1;
        end else begin
            // ----------------------------------------------------------------
            // Write to memory (when write accepted)
            // ----------------------------------------------------------------
            if (wr_en && !full) begin
                mem[state.wr_ptr] <= wr_data;
            end

            // ----------------------------------------------------------------
            // Capture read data (when read accepted)
            // ----------------------------------------------------------------
            if (rd_en && !empty) begin
                rd_data <= mem[state.rd_ptr];
            end
            // else rd_data holds its previous value (registered)

            // ----------------------------------------------------------------
            // Compute next pointers and count
            // ----------------------------------------------------------------
            // default: stay the same
            next_state = state;

            // write pointer advances on a successful write
            if (wr_en && !full) begin
                next_state.wr_ptr = state.wr_ptr + 2'd1;
            end

            // read pointer advances on a successful read
            if (rd_en && !empty) begin
                next_state.rd_ptr = state.rd_ptr + 2'd1;
            end

            // count updates
            if (wr_en && !full) begin
                next_state.cnt = state.cnt + 3'd1;
            end
            if (rd_en && !empty) begin
                next_state.cnt = next_state.cnt - 3'd1;
            end

            // ----------------------------------------------------------------
            // Register the next state
            // ----------------------------------------------------------------
            state <= next_state;

            // ----------------------------------------------------------------
            // Update status flags (registered)
            // ----------------------------------------------------------------
            full  <= (next_state.cnt == 3'd4);
            empty <= (next_state.cnt == 3'd0);
        end
    end

endmodule
