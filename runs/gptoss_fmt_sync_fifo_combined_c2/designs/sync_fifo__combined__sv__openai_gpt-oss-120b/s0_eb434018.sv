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
    localparam int PTR_W = $clog2(DEPTH); // 2 bits for depth 4

    // --------------------------------------------------------------------
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH];
    logic [PTR_W-1:0]         rd_ptr;
    logic [PTR_W-1:0]         wr_ptr;
    logic [$clog2(DEPTH+1)-1:0] count; // can represent 0..4

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic                     write_accept;
    logic                     read_accept;
    logic [PTR_W-1:0]         next_wr_ptr;
    logic [PTR_W-1:0]         next_rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] next_count;

    // --------------------------------------------------------------------
    // Combinational logic: determine actions and next state values
    // --------------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && (count != DEPTH);
        read_accept  = rd_en && (count != 0);

        next_wr_ptr = wr_ptr;
        next_rd_ptr = rd_ptr;
        next_count  = count;

        if (write_accept) begin
            next_wr_ptr = (wr_ptr + 1'b1) & (DEPTH-1);
            next_count  = count + 1;
        end
        if (read_accept) begin
            next_rd_ptr = (rd_ptr + 1'b1) & (DEPTH-1);
            next_count  = next_count - 1;
        end
    end

    // --------------------------------------------------------------------
    // Sequential logic: update storage, pointers, count, and status flags
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            count    <= '0;
            rd_data  <= 8'b0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write into memory if accepted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Capture read data if accepted
            if (read_accept) rd_data <= mem[rd_ptr];

            // Update pointers and count
            rd_ptr <= next_rd_ptr;
            wr_ptr <= next_wr_ptr;
            count  <= next_count;

            // Update status flags
            full  <= (next_count == DEPTH);
            empty <= (next_count == 0);
        end
    end

endmodule
