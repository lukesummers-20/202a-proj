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
    // Parameters
    // ------------------------------------------------------------
    localparam int DEPTH    = 4;
    localparam int PTR_W    = $clog2(DEPTH); // 2 bits

    // ------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------
    logic [7:0]               mem [DEPTH];
    logic [PTR_W-1:0]         wr_ptr;
    logic [PTR_W-1:0]         rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] cnt;          // 0 .. DEPTH

    // ------------------------------------------------------------
    // Combinational helpers
    // ------------------------------------------------------------
    logic full_cur, empty_cur;
    logic accepted_wr, accepted_rd;
    logic [$clog2(DEPTH+1)-1:0] cnt_next;

    always_comb begin
        full_cur   = (cnt == DEPTH);
        empty_cur  = (cnt == 0);

        accepted_wr = wr_en && !full_cur;
        accepted_rd = rd_en && !empty_cur;

        cnt_next = cnt + (accepted_wr ? 1'b1 : 1'b0)
                         - (accepted_rd ? 1'b1 : 1'b0);

        full  = (cnt_next == DEPTH);
        empty = (cnt_next == 0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            cnt      <= '0;
            rd_data  <= 8'd0;
        end else begin
            // Write data
            if (accepted_wr) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data
            if (accepted_rd) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (accepted_wr) wr_ptr <= wr_ptr + 1'b1;
            if (accepted_rd) rd_ptr <= rd_ptr + 1'b1;

            // Update count
            cnt <= cnt_next;
        end
    end
endmodule
