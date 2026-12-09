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
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];          // FIFO memory (depth 4)
    logic [1:0] rd_ptr;            // read pointer
    logic [1:0] wr_ptr;            // write pointer
    logic [2:0] count;             // number of items stored (0..4)

    // --------------------------------------------------------------------
    // Combinational control signals
    // --------------------------------------------------------------------
    logic write_accept;
    logic read_accept;
    logic [2:0] count_next;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // Default next count is current count
        count_next = count;
        if (write_accept && !read_accept)
            count_next = count + 1;
        else if (read_accept && !write_accept)
            count_next = count - 1;
        // when both accepted or none accepted, count stays the same
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            count    <= 3'd0;
        end else begin
            // Write operation
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read operation
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (write_accept)
                wr_ptr <= wr_ptr + 2'd1;
            if (read_accept)
                rd_ptr <= rd_ptr + 2'd1;

            // Update count
            count <= count_next;

            // Registered status flags
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end
endmodule
