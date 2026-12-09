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
    // ------------------------------------------------------------
    // Parameter and type definitions
    // ------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W  = $clog2(DEPTH); // 2 for DEPTH=4

    // ------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------
    logic [7:0]               mem        [0:DEPTH-1];
    logic [PTR_W-1:0]         wr_ptr, rd_ptr;
    logic [PTR_W:0]           count;          // up to DEPTH (needs 3 bits)

    // ------------------------------------------------------------
    // Accepted transactions
    // ------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;

    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    // ------------------------------------------------------------
    // Next-state combinational logic
    // ------------------------------------------------------------
    logic [PTR_W-1:0] next_wr_ptr, next_rd_ptr;
    logic [PTR_W:0]   next_count;

    always_comb begin
        // default: hold current state
        next_wr_ptr = wr_ptr;
        next_rd_ptr = rd_ptr;
        next_count  = count;

        // write side
        if (write_accepted) begin
            next_wr_ptr = wr_ptr + 1'b1;          // wrap automatically due to width
            next_count  = next_count + 1'b1;
        end

        // read side
        if (read_accepted) begin
            next_rd_ptr = rd_ptr + 1'b1;
            next_count  = next_count - 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= '0;
            rd_data  <= 8'd0;
        end else begin
            // Write data into memory if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Update pointers and count
            wr_ptr <= next_wr_ptr;
            rd_ptr <= next_rd_ptr;
            count  <= next_count;

            // Capture read data if read accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end
        end
    end

    // ------------------------------------------------------------
    // Status flags (registered via count)
    // ------------------------------------------------------------
    assign empty = (count == 0);
    assign full  = (count == DEPTH);

endmodule
