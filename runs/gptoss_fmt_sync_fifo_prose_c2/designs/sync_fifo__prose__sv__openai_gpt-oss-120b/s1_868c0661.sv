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

    // Pointer and counter
    typedef logic [1:0] ptr_t;
    ptr_t   wr_ptr;
    ptr_t   rd_ptr;
    logic [2:0] cnt;          // 0..4 items

    // Handshake signals
    logic write_accepted;
    logic read_accepted;

    // Next‑state combinational logic
    ptr_t   nxt_wr_ptr;
    ptr_t   nxt_rd_ptr;
    logic [2:0] nxt_cnt;

    // Accepted operations (synchronous reset does not affect these)
    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    // Compute next pointers and count
    always_comb begin
        nxt_wr_ptr = wr_ptr + (write_accepted ? 2'd1 : 2'd0);
        nxt_rd_ptr = rd_ptr + (read_accepted  ? 2'd1 : 2'd0);

        if (write_accepted && !read_accepted)
            nxt_cnt = cnt + 3'd1;
        else if (read_accepted && !write_accepted)
            nxt_cnt = cnt - 3'd1;
        else
            nxt_cnt = cnt;          // both or none
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            cnt    <= 3'd0;
            rd_data<= 8'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
        end else begin
            // Write data into FIFO
            if (write_accepted) mem[wr_ptr] <= wr_data;

            // Read data from FIFO
            if (read_accepted) rd_data <= mem[rd_ptr];

            // Update pointers and count
            wr_ptr <= nxt_wr_ptr;
            rd_ptr <= nxt_rd_ptr;
            cnt    <= nxt_cnt;

            // Update status flags (registered)
            full  <= (nxt_cnt == 3'd4);
            empty <= (nxt_cnt == 3'd0);
        end
    end

endmodule
