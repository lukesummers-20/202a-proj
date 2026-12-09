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

    // FIFO storage
    logic [7:0] mem [3:0];

    // Pointers and count
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] count;   // can hold values 0..4

    // Acceptance signals
    logic write_accept;
    logic read_accept;

    // --------------------------------------------------------------
    // Combinational logic to determine whether a write/read is accepted
    // --------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && (count != 3'd4); // not full
        read_accept  = rd_en && (count != 3'd0); // not empty
    end

    // --------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            count    <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Register read data if a read is accepted
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Store write data if a write is accepted
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Update pointers
            if (write_accept) wr_ptr <= wr_ptr + 1'b1;
            if (read_accept)  rd_ptr <= rd_ptr + 1'b1;

            // Compute next count
            logic [2:0] next_count;
            next_count = count;
            if (write_accept) next_count = next_count + 3'd1;
            if (read_accept)  next_count = next_count - 3'd1;

            // Update count and status flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end

endmodule
