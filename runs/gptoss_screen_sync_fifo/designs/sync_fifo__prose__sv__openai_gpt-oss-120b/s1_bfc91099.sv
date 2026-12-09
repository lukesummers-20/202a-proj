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

    // FIFO storage (4 x 8‑bit)
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wr_ptr, rd_ptr;   // 2‑bit pointers for depth 4
    logic [2:0] count;            // 0‑4 items (needs 3 bits)

    // Handshake signals
    logic write_accept;
    logic read_accept;
    logic [2:0] next_count;

    // ------------------------------------------------------------
    // Combinational logic: decide accepts and next count
    // ------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        next_count = count;
        if (write_accept) next_count = next_count + 1'b1;
        if (read_accept)  next_count = next_count - 1'b1;
    end

    // ------------------------------------------------------------
    // Sequential logic: storage, pointers, flags, and output data
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active‑low)
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Write data into FIFO if accepted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Capture read data if accepted
            if (read_accept)  rd_data <= mem[rd_ptr];

            // Advance pointers as needed (modulo 4)
            if (write_accept) wr_ptr <= wr_ptr + 1'b1;
            if (read_accept)  rd_ptr <= rd_ptr + 1'b1;

            // Update count and status flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end

endmodule
