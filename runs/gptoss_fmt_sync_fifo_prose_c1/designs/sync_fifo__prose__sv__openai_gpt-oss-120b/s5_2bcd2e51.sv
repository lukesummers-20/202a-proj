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

    // Pointers
    logic [1:0] rd_ptr, wr_ptr;

    // Number of elements stored (0‑4)
    logic [2:0] count, count_next;

    // Accepted operations
    logic       write_accept, read_accept;

    // --------------------------------------------------------------------
    // Combinational logic: determine accepted operations and next count
    // --------------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // Default: count unchanged
        count_next = count;
        if (write_accept && !read_accept)   count_next = count + 3'd1;
        else if (read_accept && !write_accept) count_next = count - 3'd1;
        // when both are accepted, count stays the same
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Read side
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // Write side
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // Update count and status flags
            count <= count_next;
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end

endmodule
