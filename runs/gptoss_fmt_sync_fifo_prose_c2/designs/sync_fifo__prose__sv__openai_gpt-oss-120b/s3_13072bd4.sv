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
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] count;        // 0..4
    logic [2:0] count_next;

    // Control signals
    logic write_accepted;
    logic read_accepted;

    // Combinational logic for acceptance and next count
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;
        count_next = count + (write_accepted ? 3'd1 : 3'd0)
                               - (read_accepted  ? 3'd1 : 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'b0;
            rd_ptr   <= 2'b0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Write operation
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 1'b1;
            end

            // Read operation
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update count and status flags
            count <= count_next;
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end

endmodule
