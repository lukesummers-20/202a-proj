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
    localparam DEPTH = 4;
    localparam PTR_W = $clog2(DEPTH);   // 2 bits
    localparam CNT_W = $clog2(DEPTH+1); // 3 bits (can count 0..4)

    // --------------------------------------------------------------------
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0]               fifo_mem [DEPTH];
    logic [PTR_W-1:0]         wr_ptr;
    logic [PTR_W-1:0]         rd_ptr;
    logic [CNT_W-1:0]         cnt;          // number of stored items

    // --------------------------------------------------------------------
    // Control signals (combinational)
    // --------------------------------------------------------------------
    logic                     wr_accept;
    logic                     rd_accept;

    always_comb begin
        wr_accept = wr_en && (cnt != DEPTH);
        rd_accept = rd_en && (cnt != 0);
    end

    // --------------------------------------------------------------------
    // Next-state calculations (combinational)
    // --------------------------------------------------------------------
    logic [PTR_W-1:0]         nxt_wr_ptr;
    logic [PTR_W-1:0]         nxt_rd_ptr;
    logic [CNT_W-1:0]         nxt_cnt;

    always_comb begin
        nxt_wr_ptr = wr_ptr + (wr_accept ? 1'b1 : 1'b0);
        nxt_rd_ptr = rd_ptr + (rd_accept ? 1'b1 : 1'b0);
        nxt_cnt    = cnt + (wr_accept ? 1'b1 : 1'b0) - (rd_accept ? 1'b1 : 1'b0);
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= '0;
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Update pointers and counter
            cnt    <= nxt_cnt;
            wr_ptr <= nxt_wr_ptr;
            rd_ptr <= nxt_rd_ptr;

            // Register status flags
            full  <= (nxt_cnt == DEPTH);
            empty <= (nxt_cnt == 0);

            // Write data if accepted
            if (wr_accept) begin
                fifo_mem[wr_ptr] <= wr_data;
            end

            // Capture read data if accepted
            if (rd_accept) begin
                rd_data <= fifo_mem[rd_ptr];
            end
        end
    end

endmodule
