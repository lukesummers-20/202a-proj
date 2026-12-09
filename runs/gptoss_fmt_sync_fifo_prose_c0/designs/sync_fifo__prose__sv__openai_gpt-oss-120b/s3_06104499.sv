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
    logic [7:0] mem [0:3];          // 4‑deep FIFO memory
    logic [1:0] wr_ptr, rd_ptr;     // write/read pointers (two bits)
    logic [2:0] count, count_next; // number of stored items (0‑4)

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic wr_accept, rd_accept;

    always_comb begin
        wr_accept = wr_en && !full;   // write only if not full
        rd_accept = rd_en && !empty;  // read only if not empty

        // default next count
        count_next = count;
        if (wr_accept) count_next = count_next + 3'd1;
        if (rd_accept) count_next = count_next - 3'd1;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset to empty FIFO
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            count   <= 3'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // write operation
            if (wr_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // read operation
            if (rd_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // update count and status flags
            count <= count_next;
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end
endmodule
