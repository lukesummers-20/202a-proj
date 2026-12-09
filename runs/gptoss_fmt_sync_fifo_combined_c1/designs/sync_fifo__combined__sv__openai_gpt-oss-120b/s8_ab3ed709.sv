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
    // Internal parameters and types
    // --------------------------------------------------------------------
    typedef logic [1:0] ptr_t;               // 2‑bit pointer for 0‑3
    typedef logic [2:0] cnt_t;               // 3‑bit counter for 0‑4

    // --------------------------------------------------------------------
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];                    // FIFO memory
    ptr_t       wr_ptr, rd_ptr;               // write and read pointers
    cnt_t       count;                        // number of stored items

    // --------------------------------------------------------------------
    // Combinational signals
    // --------------------------------------------------------------------
    logic write_accepted, read_accepted;
    logic [7:0] read_data;
    cnt_t       count_next;

    // Acceptance conditions use registered/full/empty values from previous cycle
    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;
    assign read_data      = mem[rd_ptr];

    // Compute next count
    always_comb begin
        count_next = count;
        if (write_accepted) count_next = count_next + 3'd1;
        if (read_accepted ) count_next = count_next - 3'd1;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset
            count   <= 3'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // Write data into memory (non‑blocking)
            if (write_accepted)
                mem[wr_ptr] <= wr_data;

            // Update pointers
            if (write_accepted)
                wr_ptr <= wr_ptr + 2'd1;
            if (read_accepted)
                rd_ptr <= rd_ptr + 2'd1;

            // Update stored count
            count <= count_next;

            // Update status flags
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);

            // Update output data (registered)
            rd_data <= read_accepted ? read_data : rd_data;
        end
    end

endmodule
