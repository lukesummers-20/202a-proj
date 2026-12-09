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
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int ADDR_W = $clog2(DEPTH);               // 2 bits
    localparam int CNT_W  = $clog2(DEPTH + 1);           // 3 bits (0..4)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];          // FIFO memory
    logic [ADDR_W-1:0] wr_ptr, rd_ptr;    // write and read pointers
    logic [CNT_W-1:0]  count;             // number of stored items

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic write_accept, read_accept;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            count      <= '0;
            wr_ptr     <= '0;
            rd_ptr     <= '0;
            rd_data    <= '0;
            full       <= 1'b0;
            empty      <= 1'b1;
        end else begin
            // Write data
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Pointer updates (wrap automatically due to width)
            if (write_accept) wr_ptr <= wr_ptr + 1'b1;
            if (read_accept)  rd_ptr <= rd_ptr + 1'b1;

            // Update count and status flags
            logic [CNT_W-1:0] count_next;
            count_next = count + (write_accept ? 1'b1 : 1'b0)
                                 - (read_accept  ? 1'b1 : 1'b0);
            count <= count_next;
            full  <= (count_next == DEPTH);
            empty <= (count_next == 0);
        end
    end

endmodule
