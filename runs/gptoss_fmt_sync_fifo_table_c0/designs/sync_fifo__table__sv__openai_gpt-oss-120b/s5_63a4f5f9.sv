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

    // ------------------------------------------------------------------------
    // FIFO storage (depth 4, width 8)
    // ------------------------------------------------------------------------
    logic [7:0] mem [0:3];

    // ------------------------------------------------------------------------
    // FIFO state: read/write pointers and item count
    // ------------------------------------------------------------------------
    typedef struct packed {
        logic [1:0] rd_ptr;   // read pointer
        logic [1:0] wr_ptr;   // write pointer
        logic [2:0] cnt;      // number of stored items (0..4)
    } fifo_state_t;

    fifo_state_t cur_state, nxt_state;

    // ------------------------------------------------------------------------
    // Registered output data
    // ------------------------------------------------------------------------
    logic [7:0] rd_data_reg;

    // ------------------------------------------------------------------------
    // Control flags (combinational)
    // ------------------------------------------------------------------------
    logic write_accept, read_accept;

    // ------------------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------------------
    always_comb begin
        // Default: hold current state
        nxt_state = cur_state;

        // Write is accepted when request present and FIFO not full
        write_accept = wr_en && (cur_state.cnt < 3'd4);
        // Read is accepted when request present and FIFO not empty
        read_accept  = rd_en && (cur_state.cnt > 3'd0);

        // Update count
        nxt_state.cnt = cur_state.cnt
                        + (write_accept ? 3'd1 : 3'd0)
                        - (read_accept  ? 3'd1 : 3'd0);

        // Advance write pointer on accepted write
        if (write_accept) begin
            nxt_state.wr_ptr = (cur_state.wr_ptr == 2'd3) ? 2'd0 : cur_state.wr_ptr + 2'd1;
        end

        // Advance read pointer on accepted read
        if (read_accept) begin
            nxt_state.rd_ptr = (cur_state.rd_ptr == 2'd3) ? 2'd0 : cur_state.rd_ptr + 2'd1;
        end
    end

    // ------------------------------------------------------------------------
    // Sequential logic: state register, memory write, read data register
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cur_state    <= '{rd_ptr:2'd0, wr_ptr:2'd0, cnt:3'd0};
            rd_data_reg <= 8'd0;
        end else begin
            cur_state <= nxt_state;

            // Perform write using the *current* write pointer
            if (write_accept) begin
                mem[cur_state.wr_ptr] <= wr_data;
            end

            // Capture read data using the *current* read pointer
            if (read_accept) begin
                rd_data_reg <= mem[cur_state.rd_ptr];
            end
        end
    end

    // ------------------------------------------------------------------------
    // Output assignments (registered through cur_state)
    // ------------------------------------------------------------------------
    assign rd_data = rd_data_reg;
    assign full    = (cur_state.cnt == 3'd4);
    assign empty   = (cur_state.cnt == 3'd0);

endmodule
