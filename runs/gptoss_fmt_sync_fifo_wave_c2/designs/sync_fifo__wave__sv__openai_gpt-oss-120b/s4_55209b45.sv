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

    // FIFO storage (depth = 4)
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] rptr, wptr;          // 2‑bit pointers (mod‑4)
    logic [2:0] count;               // 0 .. 4 items

    // Accepted operations
    logic write_accept, read_accept;

    // -----------------------------------------------------------------
    // Combinational logic: determine acceptance and status flags
    // -----------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;   // ignore write when full
        read_accept  = rd_en && !empty; // ignore read when empty
    end

    assign full  = (count == 3'd4);
    assign empty = (count == 3'd0);

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rptr     <= 2'd0;
            wptr     <= 2'd0;
            count    <= 3'd0;
            rd_data  <= 8'd0;
        end else begin
            // Write path
            if (write_accept) begin
                mem[wptr] <= wr_data;
                wptr      <= wptr + 2'd1;
            end

            // Read path
            if (read_accept) begin
                rd_data <= mem[rptr];
                rptr    <= rptr + 2'd1;
            end

            // Update count (write adds, read subtracts)
            count <= count + (write_accept ? 3'd1 : 3'd0)
                             - (read_accept  ? 3'd1 : 3'd0);
        end
    end

endmodule
