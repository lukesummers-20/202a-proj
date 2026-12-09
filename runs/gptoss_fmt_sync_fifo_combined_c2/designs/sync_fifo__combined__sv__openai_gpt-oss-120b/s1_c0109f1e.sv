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

    // Memory storage (depth 4)
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] rd_ptr, wr_ptr;
    logic [2:0] count;               // number of stored items (0..4)

    // Control signals
    logic write_acc, read_acc;

    // Next‑state combinational logic
    logic [2:0] next_count;
    logic       full_next, empty_next;
    logic [7:0] next_rd_data;

    // Determine whether a write or read is accepted this cycle
    always_comb begin
        write_acc = wr_en && (count < 3'd4);
        read_acc  = rd_en && (count > 3'd0);
    end

    // Compute next-state values
    always_comb begin
        // defaults
        next_count   = count;
        next_rd_data = rd_data;
        full_next    = full;
        empty_next   = empty;

        // read side: capture data if a read is accepted
        if (read_acc) begin
            next_rd_data = mem[rd_ptr];
        end

        // update count
        if (write_acc) next_count = next_count + 3'd1;
        if (read_acc)  next_count = next_count - 3'd1;

        // status flags
        full_next  = (next_count == 3'd4);
        empty_next = (next_count == 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            count    <= 3'd0;
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write operation
            if (write_acc) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 2'd1;
            end

            // Read operation
            if (read_acc) begin
                rd_ptr <= rd_ptr + 2'd1;
            end

            // Register next-state values
            count   <= next_count;
            rd_data <= next_rd_data;
            full    <= full_next;
            empty   <= empty_next;
        end
    end

endmodule
