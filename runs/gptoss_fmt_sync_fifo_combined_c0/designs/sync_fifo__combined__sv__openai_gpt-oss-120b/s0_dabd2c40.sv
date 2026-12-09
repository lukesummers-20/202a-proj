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
    // Memory array for 4 items of 8 bits
    logic [7:0] mem [0:3];

    // Pointers (circular buffer)
    logic [1:0] wr_ptr, rd_ptr;

    // Number of stored items (0..4)
    logic [2:0] count;

    // Acceptance flags
    logic write_accepted, read_accepted;
    logic [2:0] next_count;

    // -------------------------------------------------
    // Combinational logic for acceptance signals
    // -------------------------------------------------
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;
    end

    // Compute next count based on current count and accepted operations
    always_comb begin
        next_count = count;
        if (write_accepted) next_count = next_count + 3'd1;
        if (read_accepted)  next_count = next_count - 3'd1;
    end

    // -------------------------------------------------
    // Sequential logic
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count    <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write operation
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // Read operation
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // Update count and status flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end
endmodule
