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

    // Memory storage
    logic [7:0] mem [0:3];

    // Pointers and counters
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] count, next_count;
    logic [1:0] next_wr_ptr, next_rd_ptr;

    // Control flags
    logic write_accepted, read_accepted;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // Default: hold current state
        next_wr_ptr   = wr_ptr;
        next_rd_ptr   = rd_ptr;
        next_count    = count;

        // Determine if operations are accepted
        write_accepted = wr_en && (count != 3'd4);
        read_accepted  = rd_en && (count != 3'd0);

        // Write path
        if (write_accepted) begin
            next_wr_ptr = wr_ptr + 2'd1;
            next_count  = next_count + 3'd1;
        end

        // Read path
        if (read_accepted) begin
            next_rd_ptr = rd_ptr + 2'd1;
            next_count  = next_count - 3'd1;
        end
    end

    // ------------------------------------------------------------
    // Sequential logic: registers, memory write, status flags
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            count  <= 3'd0;
            rd_data <= 8'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
        end else begin
            // Write data into memory if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data from memory if accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers and counter
            wr_ptr <= next_wr_ptr;
            rd_ptr <= next_rd_ptr;
            count  <= next_count;

            // Update status flags (registered)
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end

endmodule
