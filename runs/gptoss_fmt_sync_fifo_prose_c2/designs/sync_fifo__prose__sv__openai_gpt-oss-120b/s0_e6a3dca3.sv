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

    // Memory storage
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wr_ptr, rd_ptr;      // 2‑bit pointers for 4 locations
    logic [2:0] count;               // 0‑4 items (needs 3 bits)

    // Control signals
    logic write_accept, read_accept;
    logic [2:0] next_count;

    // Combinational logic: determine accepted operations and next count
    always_comb begin
        write_accept = wr_en && !full;   // write only if not full
        read_accept  = rd_en && !empty;  // read only if not empty
        next_count   = count
                     + (write_accept ? 3'd1 : 3'd0)
                     - (read_accept  ? 3'd1 : 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Reset to empty state
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Write data to memory (if accepted)
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Capture read data (if accepted)
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (write_accept) wr_ptr <= wr_ptr + 2'd1;
            if (read_accept)  rd_ptr <= rd_ptr + 2'd1;

            // Update count and status flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end

endmodule
