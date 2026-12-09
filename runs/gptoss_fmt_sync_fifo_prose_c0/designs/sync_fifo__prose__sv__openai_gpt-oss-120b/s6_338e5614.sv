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
    // Memory storage
    // ------------------------------------------------------------------------
    logic [7:0] mem [0:3];

    // ------------------------------------------------------------------------
    // Pointers and counter
    // ------------------------------------------------------------------------
    logic [1:0] rd_ptr, wr_ptr;   // read and write pointers (mod‑4)
    logic [2:0] cnt;              // number of stored items (0‑4)

    // ------------------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------------------
    logic write_accepted, read_accepted;

    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    // ------------------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------------------
    logic [1:0] next_wr_ptr, next_rd_ptr;
    logic [2:0] next_cnt;
    logic       next_full, next_empty;
    logic [7:0] next_rd_data;

    always_comb begin
        // Default: hold current state
        next_wr_ptr   = wr_ptr;
        next_rd_ptr   = rd_ptr;
        next_cnt      = cnt;
        next_full     = full;
        next_empty    = empty;
        next_rd_data  = rd_data;

        // Write operation
        if (write_accepted) begin
            next_wr_ptr = wr_ptr + 2'd1;   // advance write pointer
        end

        // Read operation
        if (read_accepted) begin
            next_rd_ptr  = rd_ptr + 2'd1;  // advance read pointer
            next_rd_data = mem[rd_ptr];    // capture data from current read address
        end

        // Counter update
        if (write_accepted && !read_accepted) begin
            next_cnt = cnt + 3'd1;
        end else if (read_accepted && !write_accepted) begin
            next_cnt = cnt - 3'd1;
        end else begin
            next_cnt = cnt;                // no change when both or neither occur
        end

        // Flag generation (registered after the clock edge)
        next_full  = (next_cnt == 3'd4);
        next_empty = (next_cnt == 3'd0);
    end

    // ------------------------------------------------------------------------
    // Sequential logic (registered state)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr  <= 2'd0;
            wr_ptr  <= 2'd0;
            cnt     <= 3'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            rd_ptr  <= next_rd_ptr;
            wr_ptr  <= next_wr_ptr;
            cnt     <= next_cnt;
            full    <= next_full;
            empty   <= next_empty;
            rd_data <= next_rd_data;

            // Memory write (only when accepted)
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end
        end
    end

endmodule
