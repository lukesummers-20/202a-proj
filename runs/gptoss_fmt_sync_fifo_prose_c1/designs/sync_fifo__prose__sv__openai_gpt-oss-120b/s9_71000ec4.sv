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

    // Storage
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] count;

    // Handshake flags
    logic wr_ok, rd_ok;

    // Next‑state logic
    logic [1:0] next_wr_ptr, next_rd_ptr;
    logic [2:0] next_count;

    always_comb begin
        wr_ok = wr_en && !full;
        rd_ok = rd_en && !empty;

        // default next values
        next_wr_ptr = wr_ptr;
        next_rd_ptr = rd_ptr;
        next_count  = count;

        // update pointers when accepted
        if (wr_ok) next_wr_ptr = wr_ptr + 2'd1;
        if (rd_ok) next_rd_ptr = rd_ptr + 2'd1;

        // update count: +1 for write, -1 for read
        next_count = count + (wr_ok ? 3'd1 : 3'd0) - (rd_ok ? 3'd1 : 3'd0);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // advance pointers and counter
            wr_ptr  <= next_wr_ptr;
            rd_ptr  <= next_rd_ptr;
            count   <= next_count;

            // status flags after this cycle
            full    <= (next_count == 3'd4);
            empty   <= (next_count == 3'd0);

            // write data (non‑blocking, so read uses old memory value)
            if (wr_ok) mem[wr_ptr] <= wr_data;

            // read data
            if (rd_ok) rd_data <= mem[rd_ptr];
        end
    end

endmodule
