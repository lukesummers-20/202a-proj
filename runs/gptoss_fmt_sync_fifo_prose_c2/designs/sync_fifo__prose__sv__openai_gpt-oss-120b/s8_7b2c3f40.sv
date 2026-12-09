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
    // Parameters
    // ------------------------------------------------------------------------
    localparam int DEPTH    = 4;
    localparam int PTR_W    = $clog2(DEPTH);                 // 2 bits
    localparam int CNT_W    = $clog2(DEPTH + 1);             // 3 bits

    // ------------------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------------------
    logic [7:0] fifo_mem [0:DEPTH-1];

    // ------------------------------------------------------------------------
    // Pointers and counters
    // ------------------------------------------------------------------------
    logic [PTR_W-1:0] write_ptr, read_ptr;
    logic [CNT_W-1:0] count;

    // ------------------------------------------------------------------------
    // Accept signals
    // ------------------------------------------------------------------------
    logic wr_accept, rd_accept;

    // ------------------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------------------
    logic [PTR_W-1:0] next_write_ptr, next_read_ptr;
    logic [CNT_W-1:0] next_count;
    logic             next_full, next_empty;
    logic [7:0]      rd_data_next;

    always_comb begin
        // Acceptance based on current status
        wr_accept = wr_en && !full;
        rd_accept = rd_en && !empty;

        // Pointer calculations (wrap‑around automatically with modulo arithmetic)
        next_write_ptr = write_ptr + (wr_accept ? 1'b1 : 1'b0);
        next_read_ptr  = read_ptr  + (rd_accept ? 1'b1 : 1'b0);

        // Counter update
        next_count = count + (wr_accept ? 1'b1 : 1'b0)
                               - (rd_accept ? 1'b1 : 1'b0);

        // Flag generation
        next_full  = (next_count == DEPTH);
        next_empty = (next_count == 0);

        // Read‑data handling
        rd_data_next = rd_data;          // hold default
        if (rd_accept) begin
            rd_data_next = fifo_mem[read_ptr];
        end
    end

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            write_ptr <= '0;
            read_ptr  <= '0;
            count     <= '0;
            full      <= 1'b0;
            empty     <= 1'b1;
            rd_data   <= 8'b0;
        end else begin
            // Write memory (use old write_ptr)
            if (wr_accept) begin
                fifo_mem[write_ptr] <= wr_data;
            end

            // Register updates
            write_ptr <= next_write_ptr;
            read_ptr  <= next_read_ptr;
            count     <= next_count;
            full      <= next_full;
            empty     <= next_empty;
            rd_data   <= rd_data_next;
        end
    end
endmodule
