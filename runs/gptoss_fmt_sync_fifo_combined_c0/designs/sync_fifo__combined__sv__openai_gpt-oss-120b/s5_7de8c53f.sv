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
    // storage
    logic [7:0] mem [0:3];

    // pointers and count
    logic [1:0] wr_ptr, rd_ptr, next_wr_ptr, next_rd_ptr;
    logic [2:0] count, next_count;

    // accept signals
    logic write_accept, read_accept;
    assign write_accept = wr_en && !full;
    assign read_accept  = rd_en && !empty;

    // next count logic
    always_comb begin
        next_count = count;
        if (write_accept && !read_accept)
            next_count = count + 3'd1;
        else if (read_accept && !write_accept)
            next_count = count - 3'd1;
        // otherwise unchanged (both or none)
    end

    // next write pointer
    always_comb begin
        next_wr_ptr = wr_ptr;
        if (write_accept)
            next_wr_ptr = wr_ptr + 2'd1; // wraps automatically
    end

    // next read pointer
    always_comb begin
        next_rd_ptr = rd_ptr;
        if (read_accept)
            next_rd_ptr = rd_ptr + 2'd1;
    end

    // flag assignments (registered via count)
    assign full  = (count == 3'd4);
    assign empty = (count == 3'd0);

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count   <= 3'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            rd_data <= 8'd0;
        end else begin
            count   <= next_count;
            wr_ptr  <= next_wr_ptr;
            rd_ptr  <= next_rd_ptr;

            // write to memory
            if (write_accept)
                mem[wr_ptr] <= wr_data;

            // read from memory
            if (read_accept)
                rd_data <= mem[rd_ptr];
        end
    end
endmodule
