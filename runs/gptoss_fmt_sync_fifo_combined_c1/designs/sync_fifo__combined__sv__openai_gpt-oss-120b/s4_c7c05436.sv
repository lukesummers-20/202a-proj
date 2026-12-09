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
    logic [1:0] wr_ptr, rd_ptr;   // 2‑bit pointers (0..3)
    logic [2:0] cnt;              // count of stored items (0..4)

    // Combinational next‑state logic
    logic write_accepted, read_accepted;
    logic [2:0] cnt_next;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [7:0] rd_data_next;

    // Determine whether operations are accepted
    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    // Next count
    always_comb begin
        cnt_next = cnt;
        if (write_accepted) cnt_next = cnt_next + 1'b1;
        if (read_accepted)  cnt_next = cnt_next - 1'b1;
    end

    // Next pointers
    always_comb begin
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        if (write_accepted) wr_ptr_next = wr_ptr + 2'd1;
        if (read_accepted)  rd_ptr_next = rd_ptr + 2'd1;
    end

    // Next read data
    always_comb begin
        rd_data_next = rd_data;
        if (read_accepted) rd_data_next = mem[rd_ptr];
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data into memory
            if (write_accepted) mem[wr_ptr] <= wr_data;

            // Update state
            cnt     <= cnt_next;
            wr_ptr  <= wr_ptr_next;
            rd_ptr  <= rd_ptr_next;
            rd_data <= rd_data_next;
            full    <= (cnt_next == 3'd4);
            empty   <= (cnt_next == 3'd0);
        end
    end

endmodule
