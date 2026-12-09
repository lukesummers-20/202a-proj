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
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] count;          // 0 .. 4

    // Control signals
    logic write_accept, read_accept;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] count_next;

    // Register outputs
    logic full_reg, empty_reg;

    // -----------------------------------------------------------------
    // Combinational next‑state logic
    // -----------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && (count != 3'd4);
        read_accept  = rd_en && (count != 3'd0);

        wr_ptr_next = write_accept ? (wr_ptr + 2'd1) : wr_ptr;
        rd_ptr_next = read_accept  ? (rd_ptr + 2'd1) : rd_ptr;

        count_next = count
                   + (write_accept ? 3'd1 : 3'd0)
                   - (read_accept  ? 3'd1 : 3'd0);
    end

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            rd_data  <= 8'd0;
            full_reg <= 1'b0;
            empty_reg<= 1'b1;
        end else begin
            // Write data if accepted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Read data if accepted
            if (read_accept) rd_data <= mem[rd_ptr];

            // Update pointers and counter
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            count  <= count_next;

            // Update status flags (registered)
            full_reg  <= (count_next == 3'd4);
            empty_reg <= (count_next == 3'd0);
        end
    end

    // -----------------------------------------------------------------
    // Output assignments
    // -----------------------------------------------------------------
    assign full  = full_reg;
    assign empty = empty_reg;

endmodule
